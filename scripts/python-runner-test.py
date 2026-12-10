"""在桌面 Python 上验证 codepad_runner.py 的核心逻辑。

真机上 Chaquopy 会把 Kotlin 对象（PyWriter / PyInput）塞进 Python；这里用
等价形状的假对象模拟，重点验证：

  1. _Reader 是通过 `.readLine()` 方法调用的（这正是之前 `self._read_line()`
     直接调用对象会 TypeError 的那个 bug）；
  2. 退出码约定：0 正常 / 1 未捕获异常 / 130 被 stop() 中断；
  3. traceback 原样打到 stderr，且带 `File "...", line N`（Dart 侧靠它跳行）。

运行：python scripts/python-runner-test.py
"""

from __future__ import annotations

import io
import os
import re
import sys
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
RUNNER_DIR = os.path.join(HERE, "..", "android", "app", "src", "main", "python")
sys.path.insert(0, os.path.abspath(RUNNER_DIR))

import codepad_runner  # noqa: E402


class FakeOut:
    """模拟 Kotlin 的 PyWriter：有 write/flush 方法。"""

    def __init__(self) -> None:
        self.buf: list[str] = []

    def write(self, text: str) -> None:
        self.buf.append(str(text))

    def flush(self) -> None:
        pass

    def isatty(self) -> bool:
        return False

    def text(self) -> str:
        return "".join(self.buf)


class FakeIn:
    """模拟 Kotlin 的 PyInput：**只有** readLine() 方法，对象本身不可调用。

    如果 runner 里写的是 self._read_line()，这里会抛 TypeError —— 正是要复现的 bug。
    """

    def __init__(self, lines: list[str | None]) -> None:
        self.lines = list(lines)

    def readLine(self) -> str | None:
        if not self.lines:
            return None
        return self.lines.pop(0)


class RunnerTest(unittest.TestCase):
    def setUp(self) -> None:
        sys.modules.pop("util", None)
        self.tmp = tempfile.mkdtemp(prefix="codepad-py-")
        codepad_runner.stop()  # 清掉上一次可能残留的停止标志
        time.sleep(0)  # 让 stop 生效

    def write_script(self, source: str, name: str = "main.py") -> str:
        path = os.path.join(self.tmp, name)
        with io.open(path, "w", encoding="utf-8") as fh:
            fh.write(source)
        return path

    def run_script(self, source: str, stdin: list[str | None] | None = None,
                   argv: list[str] | None = None) -> tuple[int, str, str]:
        path = self.write_script(source)
        out, err = FakeOut(), FakeOut()
        reader = FakeIn(stdin or [None])
        code = codepad_runner.run(path, out, err, reader, argv or [])
        return code, out.text(), err.text()

    # ---- 用例 ----

    def test_print_and_exit_zero(self) -> None:
        code, out, err = self.run_script("print('hello')\nprint(1 + 1)\n")
        self.assertEqual(code, 0)
        self.assertEqual(out, "hello\n2\n")
        self.assertEqual(err, "")

    def test_input_reads_through_readLine(self) -> None:
        """这一条是回归测试：_Reader 必须调 .readLine()。"""
        code, out, _ = self.run_script(
            "n = int(input())\nprint(n * 2)\n", stdin=["21", None]
        )
        self.assertEqual(code, 0)
        self.assertEqual(out, "42\n")

    def test_output_goes_to_log_file_when_given(self) -> None:
        """真机上 Java 回调对象从 Python 调不动，输出必须能落到文件里。"""
        log_path = os.path.join(self.tmp, "run.log")
        path = self.write_script("print('文件输出')\nprint(6 * 7)\n")
        out, err = FakeOut(), FakeOut()
        code = codepad_runner.run(
            path, out, err, FakeIn([None]), [], "", log_path
        )
        self.assertEqual(code, 0)
        with io.open(log_path, "r", encoding="utf-8") as fh:
            self.assertEqual(fh.read(), "文件输出\n42\n")
        # 有文件时不再走回调（避免真机上那条静默失败的跨语言调用）
        self.assertEqual(out.text(), "")
        self.assertEqual(err.text(), "")

    def test_last_error_is_reset_between_runs(self) -> None:
        """last_error 必须每次 run 清空，否则一次故障会被反复回显。"""
        log_path = os.path.join(self.tmp, "err.log")
        path = self.write_script("raise ValueError('boom')\n")
        codepad_runner.run(path, FakeOut(), FakeOut(), FakeIn([None]), [], "", log_path)
        first = codepad_runner.last_error()
        self.assertIn("ValueError", first)
        codepad_runner.run(
            self.write_script("print('ok')\n", "ok.py"),
            FakeOut(),
            FakeOut(),
            FakeIn([None]),
            [],
            "",
            log_path,
        )
        self.assertEqual(codepad_runner.last_error(), "")

    def test_last_output_collects_stdout_and_stderr(self) -> None:
        """兜底输出：回调可能一个字都送不到界面，所以 Python 侧要留一份全文。"""
        path = self.write_script("print('hi')\nimport sys\nsys.stderr.write('bad\\n')\n")
        out, err = FakeOut(), FakeOut()
        codepad_runner.run(path, out, err, FakeIn([None]), [])
        self.assertEqual(out.text(), "hi\n")
        self.assertEqual(err.text(), "bad\n")
        self.assertEqual(codepad_runner.last_output(), "hi\nbad\n")

    def test_last_output_has_each_line_once(self) -> None:
        """走日志文件时不能再重复记一遍（文件 sink 与 _LAST_OUTPUT 只记一次）。"""
        log_path = os.path.join(self.tmp, "once.log")
        path = self.write_script("print('one')\nprint('two')\n")
        out, err = FakeOut(), FakeOut()
        codepad_runner.run(path, out, err, FakeIn([None]), [], log_path=log_path)
        self.assertEqual(codepad_runner.last_output().count("one"), 1)
        self.assertEqual(codepad_runner.last_output().count("two"), 1)

    def test_input_eof_surfaces_eoferror(self) -> None:
        code, _, err = self.run_script("v = input('num? ')\nprint(v)\n", stdin=[None])
        self.assertEqual(code, 1)
        self.assertIn("EOFError", err)

    def test_uncaught_exception_exit_one_and_traceback(self) -> None:
        code, out, err = self.run_script("def f():\n    return 1 / 0\n\nf()\n")
        self.assertEqual(code, 1)
        self.assertEqual(out, "")
        self.assertIn("Traceback (most recent call last):", err)
        self.assertIn("ZeroDivisionError", err)
        self.assertRegex(err, r'File ".*main\.py", line 2')

    def test_syntax_error_exit_one(self) -> None:
        code, _, err = self.run_script("def broken(:\n    pass\n")
        self.assertEqual(code, 1)
        self.assertIn("SyntaxError", err)

    def test_sys_exit_code_passthrough(self) -> None:
        code, _, _ = self.run_script("import sys\nsys.exit(3)\n")
        self.assertEqual(code, 3)

    def test_sys_exit_message_goes_to_stderr(self) -> None:
        code, _, err = self.run_script("import sys\nsys.exit('boom')\n")
        self.assertEqual(code, 1)
        self.assertIn("boom", err)

    def test_stop_interrupts_infinite_loop(self) -> None:
        path = self.write_script("i = 0\nwhile True:\n    i += 1\n")
        out, err = FakeOut(), FakeOut()

        def killer() -> None:
            time.sleep(0.35)
            codepad_runner.stop()

        t = threading.Thread(target=killer)
        t.start()
        code = codepad_runner.run(path, out, err, FakeIn([None]), [])
        t.join()
        self.assertEqual(code, 130)
        # 被 stop() 打断时只给一行「已停止」，不把 KeyboardInterrupt 的
        # traceback 当成用户代码的错误刷出去
        self.assertIn("[已停止]", err.text())

    def test_argv_is_passed(self) -> None:
        code, out, _ = self.run_script(
            "import sys\nprint(' '.join(sys.argv[1:]))\n", argv=["a", "b"]
        )
        self.assertEqual(code, 0)
        self.assertEqual(out, "a b\n")

    def test_argv_from_java_arraylist(self) -> None:
        """Kotlin 传的是 java.util.ArrayList：只能 len()/下标，不支持迭代。

        真机上表现为 `TypeError: 'ArrayList' object is not iterable`，
        这个假对象把同样的行为复现出来（__iter__ 直接抛 TypeError）。
        """

        class JavaList:
            def __init__(self, items):
                self._items = list(items)

            def __len__(self):
                return len(self._items)

            def __getitem__(self, index):
                if index >= len(self._items):
                    raise IndexError(index)
                return self._items[index]

            def __iter__(self):
                raise TypeError("'ArrayList' object is not iterable")

        code, out, _ = self.run_script(
            "import sys\nprint(' '.join(sys.argv[1:]))\n",
            argv=JavaList(["x", "y"]),
        )
        self.assertEqual(code, 0)
        self.assertEqual(out, "x y\n")

    def test_stdout_is_restored_after_run(self) -> None:
        real = sys.stdout
        self.run_script("print('x')\n")
        self.assertIs(sys.stdout, real)

    def test_stop_flag_cleared_between_runs(self) -> None:
        """上一次 stop() 不能污染下一次运行。"""
        codepad_runner.stop()
        code, out, _ = self.run_script("print('after stop')\n")
        self.assertEqual(code, 0)
        self.assertEqual(out, "after stop\n")

    def test_sibling_module_is_importable(self) -> None:
        """同工程的 util.py 必须能被 import —— 运行器要把脚本目录加进 sys.path。"""
        with io.open(os.path.join(self.tmp, "util.py"), "w", encoding="utf-8") as fh:
            fh.write("def add(a, b):\n    return a + b\n")
        code, out, err = self.run_script(
            "import util\nprint(util.add(1, 2))\n"
        )
        self.assertEqual(code, 0, err)
        self.assertEqual(out, "3\n")

    def test_nested_package_is_importable(self) -> None:
        """main.py 在子目录里时，`from pkg.util import x` 也要能跑。"""
        pkg_dir = os.path.join(self.tmp, "pkg")
        os.makedirs(pkg_dir, exist_ok=True)
        with io.open(os.path.join(pkg_dir, "__init__.py"), "w", encoding="utf-8") as fh:
            fh.write("")
        with io.open(os.path.join(pkg_dir, "util.py"), "w", encoding="utf-8") as fh:
            fh.write("def add(a, b):\n    return a + b\n")

        deep = os.path.join(self.tmp, "app")
        os.makedirs(deep, exist_ok=True)
        path = os.path.join(deep, "main.py")
        with io.open(path, "w", encoding="utf-8") as fh:
            fh.write("from pkg.util import add\nprint(add(2, 3))\n")

        out, err = FakeOut(), FakeOut()
        code = codepad_runner.run(path, out, err, FakeIn([None]), [], self.tmp)
        self.assertEqual(code, 0, err.text())
        self.assertEqual(out.text(), "5\n")

    def test_root_argument_wins_over_script_dir(self) -> None:
        """显式传 root 时，sys.path 里放的是 root（工程根目录）。"""
        path = self.write_script("print('ok')\n")
        out, err = FakeOut(), FakeOut()
        code = codepad_runner.run(path, out, err, FakeIn([None]), [], self.tmp)
        self.assertEqual(code, 0)
        self.assertEqual(out.text(), "ok\n")

    def test_sys_path_restored_after_run(self) -> None:
        before = list(sys.path)
        self.run_script("print('x')\n")
        self.assertEqual(sys.path, before)

    def test_import_missing_module_still_reports(self) -> None:
        code, out, err = self.run_script("import nosuchmodule\n")
        self.assertEqual(code, 1)
        self.assertIn("ModuleNotFoundError", err)

    def test_cancel_while_waiting_for_input(self) -> None:
        """卡在 input() 时点停止，应当干净地报「已停止」而不是刷 EOFError。"""
        path = self.write_script("name = input('who? ')\nprint('hi', name)\n")
        out, err = FakeOut(), FakeOut()

        class StopIn(FakeIn):
            def readLine(self):
                codepad_runner.stop()  # 模拟用户此刻点了「停止」
                return None

        code = codepad_runner.run(path, out, err, StopIn([]), [])
        self.assertEqual(code, 130)
        self.assertIn("[已停止]", err.text())
        self.assertNotIn("EOFError", err.text())

    def test_file_stdin_feeds_input_value(self) -> None:
        """真机通道：标准输入来自 Kotlin 追加写入的文件（不经 Java 回调）。"""
        path = self.write_script("name = input('who? ')\nprint('hi', name)\n")
        stdin_path = os.path.join(self.tmp, "stdin.txt")
        with io.open(stdin_path, "w", encoding="utf-8") as handle:
            handle.write("CodePad\n\u0004\n")
        out, err = FakeOut(), FakeOut()
        code = codepad_runner.run(path, out, err, None, [], "", "", stdin_path)
        self.assertEqual(code, 0)
        self.assertEqual(out.text(), "who? hi CodePad\n")
        self.assertEqual(err.text(), "")

    def test_file_stdin_waits_for_late_line(self) -> None:
        """用户是程序跑起来之后才敲字的，也必须读到（轮询追加内容）。"""
        path = self.write_script("n = int(input())\nprint(n + 1)\n")
        stdin_path = os.path.join(self.tmp, "late.txt")
        io.open(stdin_path, "w").close()
        out, err = FakeOut(), FakeOut()
        result: dict[str, int] = {}

        def target() -> None:
            result["code"] = codepad_runner.run(
                path, out, err, None, [], "", "", stdin_path
            )

        worker = threading.Thread(target=target)
        worker.start()
        time.sleep(0.2)
        with io.open(stdin_path, "a", encoding="utf-8") as handle:
            handle.write("41\n\u0004\n")
        worker.join(10)
        self.assertFalse(worker.is_alive())
        self.assertEqual(result.get("code"), 0)
        self.assertEqual(out.text(), "42\n")

    def test_file_stdin_eot_is_eof(self) -> None:
        """`\u0004` 代表 EOF：input() 抛 EOFError，而不是一直卡着。"""
        path = self.write_script("input()\n")
        stdin_path = os.path.join(self.tmp, "eot.txt")
        with io.open(stdin_path, "w", encoding="utf-8") as handle:
            handle.write("\u0004\n")
        out, err = FakeOut(), FakeOut()
        code = codepad_runner.run(path, out, err, None, [], "", "", stdin_path)
        self.assertEqual(code, 1)
        self.assertIn("EOFError", err.text())

    def test_missing_readLine_is_explained(self) -> None:
        """R8 删掉 readLine 时，last_error 要给人话解释（1.20.3 的真机现场）。"""

        class NoReadLine:
            pass

        path = self.write_script("input()\n")
        out, err = FakeOut(), FakeOut()
        code = codepad_runner.run(path, out, err, NoReadLine(), [])
        self.assertEqual(code, 1)
        self.assertIn("标准输入不可用", codepad_runner.last_error())


class TemplateTest(unittest.TestCase):
    """内置示例必须真的能跑 —— 否则用户点开就是一堆报错。"""

    TEMPLATE_FILE = os.path.join(
        HERE, "..", "lib", "features", "templates", "template_catalog.dart"
    )

    # 每个模板需要喂的 stdin（input.py 要读数字）
    STDIN = {
        "pythonInputDemo": ["5", "1", "2", "3", ""],
    }

    # 模板常量名 -> 它在真实工程里的文件名（没列出的用 <常量名>.py）
    FILE_NAMES = {
        "pythonUtilModule": "util.py",
        "pythonMultiFileDemo": "multi.py",
    }

    def setUp(self) -> None:
        sys.modules.pop("util", None)

    def templates(self) -> dict[str, str]:
        with io.open(self.TEMPLATE_FILE, encoding="utf-8") as fh:
            text = fh.read()
        blocks = re.findall(
            r"static const String (python\w+) = r'''(.*?)''';", text, re.S
        )
        return {name: body for name, body in blocks}

    def test_all_python_templates_run(self) -> None:
        blocks = self.templates()
        self.assertGreaterEqual(len(blocks), 9, f"只找到 {sorted(blocks)}")
        tmp = tempfile.mkdtemp(prefix="codepad-tpl-")
        # 先把全部模板按真实文件名落盘：multi.py 要 import 得到 util.py，
        # 「每个模板单独一个文件」的假设在这里不成立。
        paths: dict[str, str] = {}
        for name, body in blocks.items():
            file_name = self.FILE_NAMES.get(name, name + ".py")
            paths[name] = os.path.join(tmp, file_name)
            with io.open(paths[name], "w", encoding="utf-8") as fh:
                fh.write(body)

        for name in blocks:
            with self.subTest(template=name):
                codepad_runner.stop()
                time.sleep(0)
                path = paths[name]
                out, err = FakeOut(), FakeOut()
                stdin = list(self.STDIN.get(name, [])) + [None]
                code = codepad_runner.run(path, out, err, FakeIn(stdin), [])
                self.assertEqual(code, 0, f"{name} 退出码 {code}\n{err.text()}")
                self.assertTrue(out.text().strip(), f"{name} 没有任何输出")
                self.assertEqual(err.text(), "", f"{name} 有 stderr 输出")


if __name__ == "__main__":
    unittest.main(verbosity=2)

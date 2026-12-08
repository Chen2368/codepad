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


if __name__ == "__main__":
    unittest.main(verbosity=2)

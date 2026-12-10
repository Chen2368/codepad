"""CodePad 的 Python 运行器。

由 Kotlin 侧通过 Chaquopy 调用：`codepad_runner.run(path, out, err, stdin, argv)`。

设计要点：
1. **输出重定向**：把 sys.stdout / sys.stderr 换成会回调 Kotlin 的对象，
   这样平板上的控制台能实时看到 print 的内容；
2. **标准输入**：sys.stdin 从 Kotlin 侧的阻塞队列读（支持 input()）；
3. **可中断**：用 sys.settrace 在执行期间周期性检查停止标志，
   用户点「停止」时抛 KeyboardInterrupt —— 否则死循环的 Python 脚本只能杀 App。
"""

import os
import sys
import traceback

# 停止标志：Kotlin 侧通过 stop() 置位
_STOP = {"value": False}

# 运行器版本：自检里会读它，用来确认设备上跑的是哪一份 runner
# （升级后这里还是旧值，就说明 APK 里的 app.imy 没被换掉）
RUNNER_VERSION = "1.19.3"

# Kotlin 侧把 argv 拼成一整串传过来，避免 java.util.ArrayList 的迭代坑
ARGV_SEP = "\u001f"


def stop():
    """请求停止（由 Kotlin 在工作线程外调用）。"""
    _STOP["value"] = True


def _to_str_list(value):
    """把 Kotlin 传过来的参数变成 Python 的字符串列表。

    现在的调用约定是**一整串**（用 `ARGV_SEP` 分隔），彻底绕开
    `java.util.ArrayList` 不支持迭代的问题；同时保留旧的列表形态兜底，
    先试常规迭代，不行再退回按下标取。
    """
    if value is None:
        return []
    if isinstance(value, str):
        return [part for part in value.split(ARGV_SEP) if part]
    try:
        return [str(item) for item in value]
    except TypeError:
        pass
    try:
        count = len(value)
    except Exception:
        return []
    items = []
    for index in range(count):
        try:
            items.append(str(value[index]))
        except Exception:
            break
    return items


class _Writer:
    """把 write/flush 转发给 Kotlin 的回调对象。"""

    def __init__(self, callback):
        self._cb = callback

    def write(self, text):
        if text:
            try:
                self._cb.write(str(text))
            except Exception:
                pass
        return len(text)

    def flush(self):
        try:
            self._cb.flush()
        except Exception:
            pass

    def isatty(self):
        return False

    def writable(self):
        return True


class _Reader:
    """从 Kotlin 侧的阻塞队列读一行；读到 None 表示 EOF。

    注意：Chaquopy 里 Java 对象**不能当函数调用**，所以必须写成
    `self._read_line.readLine()`，写成 `self._read_line()` 会 TypeError。
    """

    def __init__(self, read_line):
        self._read_line = read_line

    def _next_line(self):
        line = self._read_line.readLine()
        if line is None and _STOP["value"]:
            # 用户是点「停止」才导致读不到输入的：当成中断，别让 input()
            # 抛 EOFError 在控制台刷一大段 traceback。
            raise KeyboardInterrupt()
        return line

    def readline(self, size=-1):
        line = self._next_line()
        if line is None:
            return ""
        return str(line) + "\n"

    def read(self, size=-1):
        chunks = []
        while True:
            line = self._next_line()
            if line is None:
                break
            chunks.append(str(line) + "\n")
        return "".join(chunks)

    def isatty(self):
        return False

    def readable(self):
        return True


def _tracer(frame, event, arg):
    """每执行一行检查一次停止标志（开销约 5%~20%，换来「可停止」）。"""
    if _STOP["value"] and event == "line":
        raise KeyboardInterrupt()
    return _tracer


def run(path, out_cb, err_cb, read_line, argv, root=""):
    """执行一个 .py 文件。返回退出码（0 正常，1 异常，130 被中断）。"""
    _STOP["value"] = False

    old_stdout, old_stderr, old_stdin = sys.stdout, sys.stderr, sys.stdin
    old_argv, old_trace = sys.argv, sys.gettrace()

    sys.stdout = _Writer(out_cb)
    sys.stderr = _Writer(err_cb)
    sys.stdin = _Reader(read_line)
    sys.argv = [str(path)] + _to_str_list(argv)

    exit_code = 0

    # 同工程的其它 .py 与主脚本放在同一目录；不加 sys.path 的话
    # `import util` 一定 ModuleNotFoundError（初学者最难懂的报错之一）。
    script_dir = os.path.dirname(os.path.abspath(path))
    # 工程根目录：main.py 在 pkg/ 下时，`import pkg.util` 靠的是根目录在 sys.path 里
    project_root = os.path.abspath(root) if root else os.path.dirname(script_dir)

    added_paths = []
    for search_dir in (project_root, script_dir):
        if search_dir not in sys.path:
            sys.path.insert(0, search_dir)
            added_paths.append(search_dir)

    # 同一个解释器里反复运行，上一轮的 `import util` 还留在 sys.modules，
    # 改了 util.py 也不生效 —— 每次运行前把工程目录里的模块清掉。
    purge_prefix = project_root + os.sep
    for module_name in list(sys.modules):
        module_file = getattr(sys.modules.get(module_name), "__file__", None)
        if not module_file:
            continue
        try:
            module_abs = os.path.abspath(module_file)
        except (OSError, ValueError):
            continue
        if module_abs.startswith(purge_prefix):
            del sys.modules[module_name]

    sys.settrace(_tracer)
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as handle:
            source = handle.read()
        code = compile(source, path, "exec")
        globals_dict = {
            "__name__": "__main__",
            "__file__": path,
            "__builtins__": __builtins__,
        }
        exec(code, globals_dict)
    except SystemExit as error:
        code_value = error.code
        if code_value is None:
            exit_code = 0
        elif isinstance(code_value, int):
            exit_code = code_value
        else:
            sys.stderr.write(str(code_value) + "\n")
            exit_code = 1
    except KeyboardInterrupt:
        sys.stderr.write("\n[已停止]\n")
        exit_code = 130
    except BaseException:
        traceback.print_exc()
        exit_code = 1
    finally:
        sys.settrace(old_trace)
        sys.stdout, sys.stderr, sys.stdin = old_stdout, old_stderr, old_stdin
        sys.argv = old_argv
        for added in added_paths:
            if added in sys.path:
                sys.path.remove(added)

    return exit_code

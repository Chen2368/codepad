"""CodePad 的 Python 运行器。

由 Kotlin 侧通过 Chaquopy 调用：`codepad_runner.run(path, out, err, stdin, argv)`。

设计要点：
1. **输出重定向**：把 sys.stdout / sys.stderr 换成会回调 Kotlin 的对象，
   这样平板上的控制台能实时看到 print 的内容；
2. **标准输入**：sys.stdin 读 Kotlin 追加写入的文件（支持 input()）；
   不用 Java 对象回调 —— release 包里 R8 会把只在 Python 侧调用的方法删掉
   （1.20.3 之前真机上 input() 就报 `readLine` 不存在）；
3. **可中断**：用 sys.settrace 在执行期间周期性检查停止标志，
   用户点「停止」时抛 KeyboardInterrupt —— 否则死循环的 Python 脚本只能杀 App。
"""

import os
import sys
import time
import traceback

# 停止标志：Kotlin 侧通过 stop() 置位
_STOP = {"value": False}

# 运行器版本：自检里会读它，用来确认设备上跑的是哪一份 runner
# （升级后这里还是旧值，就说明 APK 里的 app.imy 没被换掉）
RUNNER_VERSION = "1.20.4"

# 运行期错误：跨语言调用失败时记在这里，Kotlin 跑完会读走并回显，
# 否则这类错误在 Python 侧被吞掉，界面上只看到「没有输出」。
_LAST_ERROR = {"value": ""}
# 本次运行写过的所有输出（stdout+stderr）。Kotlin 在 run() 返回后读一次：
# 真机上通道回调可能一个字都没送到界面，这个缓冲是最后一道保险。
_LAST_OUTPUT = {"value": []}


def _note_error(text):
    """记一条错误（保留第一条，后面的追加在换行后）。"""
    if not text:
        return
    if _LAST_ERROR["value"]:
        _LAST_ERROR["value"] = _LAST_ERROR["value"] + "\n" + text
    else:
        _LAST_ERROR["value"] = text


def last_output():
    """本次运行的全部输出（stdout+stderr 混在一起，按写入顺序）。"""
    try:
        return "".join(_LAST_OUTPUT["value"])
    except Exception:
        return ""


def last_error():
    """Kotlin 侧在 run() 结束后读取：空串表示运行期没出岔子。"""
    return _LAST_ERROR["value"]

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
    """把 write/flush 交给一个 sink：正常是日志文件对象，退路是 Kotlin 回调对象。

    真机上发现「脚本 exit 0 但控制台一个字都没有」——Chaquopy 把 Java 回调对象
    交给 Python 后，`self._cb.write(...)` 这条跨语言调用会静默失败（异常被吞掉），
    所以现在优先写**文件**，由 Kotlin 侧 tail 文件再转发给界面。
    """

    def __init__(self, sink):
        self._sink = sink

    def write(self, text):
        if not text:
            return 0
        try:
            _LAST_OUTPUT["value"].append(str(text))
        except Exception:
            pass
        try:
            self._sink.write(str(text))
        except Exception as error:
            _note_error("写输出失败：%r" % (error,))
        return len(text)

    def flush(self):
        try:
            self._sink.flush()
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


class _FileStdin:
    """从 Kotlin 追加写入的文件里读标准输入：一行一条，`\u0004` 表示 EOF。

    为什么不用 Java 对象回调：release 包里 R8 会把「只被 Python 调用」的方法
    当死代码删掉，真机上 `read_line.readLine()` 直接 AttributeError。
    走文件就完全不依赖跨语言反射，稳定得多。
    """

    _EOT = "\u0004"

    def __init__(self, path):
        self._path = path
        self._offset = 0
        self._buffer = ""

    def _pump(self):
        try:
            with open(self._path, "r", encoding="utf-8", errors="replace") as handle:
                handle.seek(self._offset)
                data = handle.read()
                self._offset = handle.tell()
                self._buffer += data
        except FileNotFoundError:
            pass
        except OSError as error:
            _note_error("读取标准输入失败：%r" % (error,))

    def _next_line(self):
        while True:
            break_at = self._buffer.find("\n")
            if break_at >= 0:
                line = self._buffer[:break_at]
                self._buffer = self._buffer[break_at + 1:]
                if line == self._EOT:
                    return None
                return line
            if _STOP["value"]:
                raise KeyboardInterrupt()
            self._pump()
            time.sleep(0.02)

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

    def readable(self):
        return True

    def close(self):
        pass


def _tracer(frame, event, arg):
    """每执行一行检查一次停止标志（开销约 5%~20%，换来「可停止」）。"""
    if _STOP["value"] and event == "line":
        raise KeyboardInterrupt()
    return _tracer


def run(path, out_cb, err_cb, read_line, argv, root="", log_path="", input_path=""):
    """执行一个 .py 文件。返回退出码（0 正常，1 异常，130 被中断）。

    `log_path` 非空时，stdout/stderr 直接写这个文件（Kotlin 侧 tail 它再转发），
    不走 Java 回调 —— 真机上 Java 回调对象从 Python 侧调用会静默失败。
    """
    _STOP["value"] = False
    _LAST_ERROR["value"] = ""
    del _LAST_OUTPUT["value"][:]

    log_handle = None
    if log_path:
        try:
            log_handle = open(log_path, "w", encoding="utf-8", buffering=1)
        except Exception as error:
            _note_error("无法创建输出文件 %s：%r" % (log_path, error))

    old_stdout, old_stderr, old_stdin = sys.stdout, sys.stderr, sys.stdin
    old_argv, old_trace = sys.argv, sys.gettrace()

    if log_handle is not None:
        sys.stdout = _Writer(log_handle)
        sys.stderr = _Writer(log_handle)
    else:
        sys.stdout = _Writer(out_cb)
        sys.stderr = _Writer(err_cb)
    if input_path:
        sys.stdin = _FileStdin(input_path)
    else:
        sys.stdin = _Reader(read_line)
        # 真机诊断：R8 会把「只被 Python 调用」的 Java 方法删掉，那时 input()
        # 只会抛 AttributeError: readLine。提前记一句人能看懂的话。
        try:
            getattr(read_line, "readLine")
        except AttributeError:
            _note_error(
                "标准输入不可用：Kotlin 侧 readLine 方法不存在（release 精简时被删），"
                "input() 会失败。"
            )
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
        _note_error(traceback.format_exc())
        traceback.print_exc()
        exit_code = 1
    finally:
        sys.settrace(old_trace)
        sys.stdout, sys.stderr, sys.stdin = old_stdout, old_stderr, old_stdin
        sys.argv = old_argv
        for added in added_paths:
            if added in sys.path:
                sys.path.remove(added)
        if log_handle is not None:
            try:
                log_handle.flush()
                log_handle.close()
            except Exception as error:
                _note_error("关闭输出文件失败：%r" % (error,))

    return exit_code

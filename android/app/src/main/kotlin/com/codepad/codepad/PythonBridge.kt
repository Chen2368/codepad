package com.codepad.codepad

import android.os.Handler
import android.os.Looper
import com.chaquo.python.PyObject
import com.chaquo.python.Python
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Python 运行时桥（channel `codepad/python`）。
 *
 * 用 Chaquopy 把 CPython 嵌进 App：脚本在**进程内的后台线程**执行，
 * 输出通过回调实时转发到 Dart；`input()` 从阻塞队列读（Dart 送行 / EOF）。
 *
 * 与 C 的区别：C 走独立子进程（段错误不影响 App），Python 在进程内 —— 
 * 所以中断靠 Python 侧 settrace 检查停止标志，而不是杀进程。
 */
class PythonBridge(
    private val context: android.content.Context,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {

    private val main = Handler(Looper.getMainLooper())

    private val stdinQueue = LinkedBlockingQueue<String?>()
    private var worker: Thread? = null
    @Volatile private var running = false
    @Volatile private var cancelled = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val initError = ensureStarted()
        if (initError != null) {
            result.error("python_init", initError, null)
            return
        }
        when (call.method) {
            "probe" -> {
                try {
                    val py = Python.getInstance()
                    val version = py.getModule("sys").get("version").toString()
                    // 设备上跑的到底是哪一份 runner：旧 APK 里没有这个常量，
                    // 自检里看到 "missing" 就是包没换掉（缓存/装错包），不是逻辑问题。
                    val runner = try {
                        py.getModule("codepad_runner").get("RUNNER_VERSION").toString()
                    } catch (missing: Throwable) {
                        "missing"
                    }
                    result.success(
                        mapOf("available" to true, "version" to version, "runner" to runner),
                    )
                } catch (error: Throwable) {
                    result.success(
                        mapOf("available" to false, "error" to error.stackTraceToString()),
                    )
                }
            }

            "run" -> {
                val path = call.argument<String>("path")
                val argv = call.argument<List<String>>("args") ?: emptyList()
                // 工程根目录：main.py 在子目录里时，`import pkg.util` 需要它
                val root = call.argument<String>("root")
                if (path == null) {
                    result.error("no_path", "缺少脚本路径", null)
                    return
                }
                if (running) {
                    result.error("busy", "已有 Python 脚本在运行", null)
                    return
                }
                startRun(File(path), root, argv, result)
            }

            "stdin" -> {
                val text = call.argument<String>("text") ?: ""
                stdinQueue.offer(text)
                result.success(true)
            }

            "closeStdin" -> {
                stdinQueue.offer(null)
                result.success(true)
            }

            "cancel" -> {
                cancelled = true
                stdinQueue.offer(null)
                try {
                    Python.getInstance()
                        .getModule("codepad_runner")
                        .callAttr("stop")
                } catch (ignored: Throwable) {
                }
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }

    /**
     * Chaquopy 必须先 `Python.start(AndroidPlatform(...))` 才能用。
     *
     * MainActivity 里已经初始化过一次；这里再兜一层，保证任何调用路径
     * （包括以后从别处进来的调用）都不会拿到「GenericPlatform」那个错误。
     * 返回 null 表示可用，否则返回带完整堆栈的说明。
     */
    private fun ensureStarted(): String? {
        if (Python.isStarted()) {
            return null
        }
        return try {
            Python.start(com.chaquo.python.android.AndroidPlatform(context))
            null
        } catch (error: Throwable) {
            "Python 初始化失败：\n" + error.stackTraceToString()
        }
    }

    private fun startRun(
        file: File,
        root: String?,
        argv: List<String>,
        result: MethodChannel.Result,
    ) {
        if (!file.isFile) {
            result.error("not_found", "脚本不存在：${file.absolutePath}", null)
            return
        }
        running = true
        cancelled = false
        stdinQueue.clear()

        val started = System.currentTimeMillis()
        worker = Thread {
            var exitCode = 1
            var failure: String? = null
            try {
                val py = Python.getInstance()
                val runner = py.getModule("codepad_runner")
                val out = PyWriter("stdout")
                val err = PyWriter("stderr")
                val reader = PyInput()
                val code = runner.callAttr(
                    "run",
                    file.absolutePath,
                    out,
                    err,
                    reader,
                    // 参数拼成一整串（\u001f 分隔）：Chaquopy 的 java.util.ArrayList
                    // 只支持 len()/下标，不支持迭代，直接传列表在真机上会抛
                    // TypeError: 'ArrayList' object is not iterable
                    argv.joinToString("\u001f"),
                    root ?: "",
                )
                exitCode = code.toInt()
            } catch (error: Throwable) {
                failure = error.stackTraceToString()
                // Python 异常已在脚本里打印过 traceback，这里只兜底
                main.post { channel.invokeMethod("onOutput", mapOf("stream" to "stderr", "text" to "$failure\n")) }
            } finally {
                val duration = System.currentTimeMillis() - started
                val wasCancelled = cancelled
                running = false
                worker = null
                main.post {
                    result.success(
                        mapOf(
                            "exitCode" to exitCode,
                            "durationMs" to duration,
                            "cancelled" to wasCancelled,
                            "error" to failure,
                        ),
                    )
                }
            }
        }.also { it.name = "codepad-python"; it.start() }
    }

    /** 供 Python 调用：write/flush 转发到 Dart。 */
    inner class PyWriter(private val stream: String) {
        fun write(text: String) {
            if (text.isEmpty()) {
                return
            }
            main.post { channel.invokeMethod("onOutput", mapOf("stream" to stream, "text" to text)) }
        }

        fun flush() {
            // 立即转发即可，无需额外处理
        }
    }

    /** 供 Python 调用：阻塞读一行；EOF 返回 null。 */
    inner class PyInput {
        @Suppress("unused")
        fun readLine(): String? {
            return try {
                stdinQueue.poll(10, TimeUnit.MINUTES)
            } catch (interrupted: InterruptedException) {
                null
            }
        }
    }

    fun dispose() {
        cancelled = true
        stdinQueue.offer(null)
        worker?.interrupt()
        worker = null
        running = false
    }
}
package com.codepad.codepad

import android.os.Handler
import android.os.Looper
import android.util.Log
import com.chaquo.python.PyObject
import com.chaquo.python.Python
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Python 运行时桥（channel `codepad/python`）。
 *
 * 用 Chaquopy 把 CPython 嵌进 App：脚本在**进程内的后台线程**执行，
 * 输出写文件由 Kotlin 侧 tail 转发给 Dart；`input()` 读 Dart 追加写入的文件。
 * （两条通道都走文件，不依赖 Python→Java 的方法回调：R8 会把那种方法删掉。）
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
                    // __file__ 则告诉我们它是从 APK 资产读的、还是从 filesDir 里
                    // 解出来的旧副本读的 —— 后者是「升级后行为没变」的典型原因。
                    val runnerModule = try {
                        py.getModule("codepad_runner")
                    } catch (missing: Throwable) {
                        null
                    }
                    val runner = try {
                        runnerModule?.get("RUNNER_VERSION")?.toString() ?: "missing"
                    } catch (missing: Throwable) {
                        "missing"
                    }
                    val runnerFile = try {
                        runnerModule?.get("__file__")?.toString() ?: "?"
                    } catch (missing: Throwable) {
                        "?"
                    }
                    result.success(
                        mapOf(
                            "available" to true,
                            "version" to version,
                            "runner" to runner,
                            "runnerFile" to runnerFile,
                        ),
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

            // 标准输入写进文件，Python 侧轮询读取（codepad_runner._FileStdin）。
            // 不走 Java 回调：release 包里 R8 会删掉只在 Python 侧调用的方法，
            // 真机上 readLine 直接不存在，input() 必挂。
            "stdin" -> {
                val text = call.argument<String>("text") ?: ""
                appendStdin(text + "\n")
                result.success(true)
            }

            "closeStdin" -> {
                appendStdin("\u0004\n")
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
        emittedChars.set(0)

        // 输出走文件：Python 写、这里 tail，再由通道转给 Dart。
        // 直接传 Java 回调对象的话，真机上 `cb.write(...)` 会静默失败，
        // 界面上只看到「脚本跑完了但一个字都没有」。
        val logFile = File(File(context.cacheDir, "run"), "python-${System.currentTimeMillis()}.log")
        logFile.parentFile?.mkdirs()
        // 标准输入通道：本次运行专用的追加文件，Python 侧按偏移轮询
        val stdinFile = File(logFile.parentFile, logFile.name.removeSuffix(".log") + ".in")
        try {
            stdinFile.writeText("")
        } catch (ignored: Exception) {
        }
        inputFile = stdinFile

        val started = System.currentTimeMillis()
        worker = Thread {
            var exitCode = 1
            var failure: String? = null
            var captured = ""
            var tailer: Thread? = null
            try {
                val py = Python.getInstance()
                val runner = py.getModule("codepad_runner")
                val out = PyWriter("stdout")
                val err = PyWriter("stderr")
                val reader = PyInput()
                // 注意：Thread { ... } 只是**造对象**，不 start 就永远不跑。
                // 1.19.4/1.20.0 的输出静默消失就是这一行漏了 start()。
                tailer = startOutputTailer(logFile).also { it.start() }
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
                    logFile.absolutePath,
                    stdinFile.absolutePath,
                )
                exitCode = code.toInt()
                // 运行期（跨语言调用、文件写入）出的错都记在 last_error 里，
                // 不读出来的话界面上只有「没有输出」，没法查。
                val recorded = try {
                    runner.callAttr("last_error").toString()
                } catch (ignored: Throwable) {
                    ""
                }
                if (recorded.isNotEmpty()) {
                    failure = recorded
                }
                // 兜底：Python 侧把本次输出全留着，Kotlin 一个字都没转出去时补发一次。
                // 真机上「exit 0 但界面空白」就是这条链断了，靠这个字段至少能看见内容。
                captured = try {
                    runner.callAttr("last_output").toString()
                } catch (ignored: Throwable) {
                    ""
                }
                if (captured.isNotEmpty() && emittedChars.get() == 0) {
                    main.post {
                        channel.invokeMethod(
                            "onOutput",
                            mapOf("stream" to "stdout", "text" to captured),
                        )
                    }
                }
            } catch (error: Throwable) {
                failure = error.stackTraceToString()
                // Python 异常已在脚本里打印过 traceback，这里只兜底
                main.post { channel.invokeMethod("onOutput", mapOf("stream" to "stderr", "text" to "$failure\n")) }
            } finally {
                running = false
                tailer?.let { thread ->
                    thread.interrupt()
                    try {
                        thread.join(1500)
                    } catch (ignored: InterruptedException) {
                    }
                }
                logFile.delete()
                stdinFile.delete()
                inputFile = null
                val duration = System.currentTimeMillis() - started
                val wasCancelled = cancelled
                worker = null
                main.post {
                    result.success(
                        mapOf(
                            "exitCode" to exitCode,
                            "durationMs" to duration,
                            "cancelled" to wasCancelled,
                            "error" to failure,
                            "output" to captured,
                            "emitted" to emittedChars.get(),
                        ),
                    )
                }
            }
        }.also { it.name = "codepad-python"; it.start() }
    }

    /**
     * 盯着 Python 写的输出文件，把新增内容转发给 Dart。
     *
     * 用 `File.length()` + `RandomAccessFile` 的偏移轮询，60 ms 一轮；
     * 解码时只往下发到最后一个换行，避免多字节汉字被切一半。
     */
    /** tailer 已经转发出去的字符数：用来判断「有没有一个字到界面上」。 */
    private val emittedChars = java.util.concurrent.atomic.AtomicInteger(0)

    private fun startOutputTailer(logFile: File): Thread = Thread {
        var position = 0L
        var pending = ByteArray(0)
        val buffer = ByteArray(8 * 1024)

        fun emit(text: String) {
            if (text.isEmpty()) {
                return
            }
            emittedChars.addAndGet(text.length)
            main.post { channel.invokeMethod("onOutput", mapOf("stream" to "stdout", "text" to text)) }
        }

        fun decode(bytes: ByteArray, flushAll: Boolean): String {
            val merged = ByteArray(pending.size + bytes.size)
            System.arraycopy(pending, 0, merged, 0, pending.size)
            System.arraycopy(bytes, 0, merged, pending.size, bytes.size)
            if (flushAll) {
                pending = ByteArray(0)
                return String(merged, Charsets.UTF_8)
            }
            var cut = -1
            for (index in merged.indices.reversed()) {
                if (merged[index] == '\n'.code.toByte()) {
                    cut = index + 1
                    break
                }
            }
            if (cut < 0) {
                pending = merged
                return ""
            }
            pending = merged.copyOfRange(cut, merged.size)
            return String(merged, 0, cut, Charsets.UTF_8)
        }

        while (true) {
            try {
                if (logFile.length() > position) {
                    RandomAccessFile(logFile, "r").use { handle ->
                        handle.seek(position)
                        val read = handle.read(buffer)
                        if (read > 0) {
                            position += read
                            emit(decode(buffer.copyOf(read), flushAll = false))
                        }
                    }
                }
            } catch (ignored: Throwable) {
                // 文件可能刚被删掉/还没建好，下一轮再看
            }
            if (Thread.currentThread().isInterrupted) {
                break
            }
            try {
                Thread.sleep(60)
            } catch (ignored: InterruptedException) {
                break
            }
        }
        // 收尾：把剩下没换行的尾巴也发出去
        try {
            if (logFile.length() > position) {
                RandomAccessFile(logFile, "r").use { handle ->
                    handle.seek(position)
                    val read = handle.read(buffer)
                    if (read > 0) {
                        position += read
                        emit(decode(buffer.copyOf(read), flushAll = true))
                    }
                }
            }
            if (pending.isNotEmpty()) {
                emit(String(pending, Charsets.UTF_8))
                pending = ByteArray(0)
            }
        } catch (ignored: Throwable) {
        }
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

    /** 本次运行的标准输入文件（追加写；Python 侧轮询新增内容）。 */
    @Volatile
    private var inputFile: File? = null

    /** 往标准输入文件追加一行；没有运行中的任务时静默忽略。 */
    @Synchronized
    private fun appendStdin(text: String) {
        val file = inputFile ?: return
        try {
            FileOutputStream(file, true).use { output ->
                output.write(text.toByteArray(Charsets.UTF_8))
                output.flush()
            }
        } catch (error: Exception) {
            Log.w("CodePadPython", "写入标准输入失败", error)
        }
    }

    /**
     * 供 Python 调用的老通道（现在只在没有 input 文件时作为兜底）。
     *
     * 注意：这个方法**只从 Python 侧调用**，R8 看不出来会整个删掉 ——
     * `proguard-rules.pro` 里有对应的 -keep，删了就会退化成
     * AttributeError: 'PyInput' object has no attribute 'readLine'。
     */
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
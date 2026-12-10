package com.codepad.codepad

import android.content.Intent
import android.util.Log
import com.chaquo.python.Python
import com.chaquo.python.android.AndroidPlatform
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.PrintWriter
import java.io.StringWriter
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class MainActivity : FlutterActivity() {

    private var storageBridge: StorageBridge? = null
    private var pythonBridge: PythonBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        installCrashHandler()

        // 升级后强制刷新 Chaquopy 解包缓存：不刷新的话，设备上可能还在用
        // 上一个版本解出来的 Python 代码（表现为报错行号指向旧文件、改了却没效果）。
        dropChaquopyCacheOnUpgrade()

        // Chaquopy 必须先 start：FlutterActivity 不是 PyApplication，否则 Chaquopy
        // 退回 GenericPlatform 并抛「Cannot use GenericPlatform on Android」，
        // Python 就完全跑不起来（C 走 tcc 子进程，不受影响，所以只有 Python 挂）。
        if (!Python.isStarted()) {
            Python.start(AndroidPlatform(applicationContext))
        }

        val compilerChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "codepad/compiler")
        compilerChannel.setMethodCallHandler(NativeCompiler(applicationContext, compilerChannel))

        val pythonChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "codepad/python")
        pythonBridge = PythonBridge(applicationContext, pythonChannel)
        pythonChannel.setMethodCallHandler(pythonBridge)

        val storageChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "codepad/storage")
        val bridge = StorageBridge(this, storageChannel)
        storageChannel.setMethodCallHandler(bridge)
        storageBridge = bridge
    }

    /**
     * 未捕获的 Java/Kotlin 异常写一份到 filesDir/diag/crash-native.log。
     *
     * 注意：**它抓不到 JIT 代码里的段错误**（tcc 跑飞的 C 程序直接给进程发 SIGSEGV），
     * 那种情况靠 darwin/ART 的默认处理直接把进程干掉，只能靠 Dart 侧写的「会话标记」
     * 在下次启动时判断「上次没正常收尾」。
     */
    private fun installCrashHandler() {
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            try {
                val dir = File(filesDir, "diag")
                dir.mkdirs()
                val stamp = SimpleDateFormat("yyyy-MM-dd HH:mm:ss.SSS", Locale.US)
                    .format(Date())
                val writer = StringWriter()
                throwable.printStackTrace(PrintWriter(writer))
                File(dir, "crash-native.log").appendText(
                    "\n=== $stamp  thread=${thread.name} ===\n" + writer.toString(),
                )
            } catch (error: Throwable) {
                Log.e("CodePadCrash", "写崩溃日志失败", error)
            }
            previous?.uncaughtException(thread, throwable)
        }
    }

    /**
     * 版本号变了就删掉 Chaquopy 的解包目录，逼它下次启动重新从 APK 里解。
     *
     * Chaquopy 把标准库与 `app.imy` 解到 `filesDir/chaquopy/`。正常升级时它会
     * 自己判断，但真机上出现过「APK 换了、解出来的还是旧 Python 代码」的情况：
     * 报错行号一直指向旧文件，改代码看不出任何效果。这里用版本号做一次保险。
     */
    private fun dropChaquopyCacheOnUpgrade() {
        try {
            val current = packageManager.getPackageInfo(packageName, 0).versionCode
            val prefs = getSharedPreferences("codepad", MODE_PRIVATE)
            val last = prefs.getInt("chaquopyVersionCode", -1)
            if (last == current) {
                return
            }
            val dir = File(filesDir, "chaquopy")
            if (dir.exists()) {
                dir.deleteRecursively()
            }
            prefs.edit().putInt("chaquopyVersionCode", current).apply()
            Diag.append(this, "chaquopy-cache-dropped", "from=$last to=$current")
        } catch (error: Throwable) {
            Log.w("CodePad", "清理 Chaquopy 缓存失败", error)
        }
    }

    // 生命周期与内存：区分「切后台被系统回收」与「前台运行中崩掉」，
    // 并把内存快照写进日志 —— 判断 OOM 全靠它。
    override fun onResume() {
        super.onResume()
        Diag.append(this, "app-resume", Diag.memSummary())
    }

    override fun onPause() {
        Diag.append(this, "app-pause", Diag.memSummary())
        super.onPause()
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        // 先交给桥接处理（选择本地 APK）；不是它的请求再走默认流程
        if (storageBridge?.onActivityResult(requestCode, resultCode, data) == true) {
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }
}
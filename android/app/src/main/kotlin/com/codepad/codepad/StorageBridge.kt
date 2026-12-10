package com.codepad.codepad

import android.app.Activity
import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/**
 * 「存储与更新」相关的原生能力：
 *  · 把工程目录打包导出到系统「下载」（MediaStore，Android 10+ 免存储权限）
 *  · 打开系统的「下载」界面
 *  · 让用户从本地挑一个 APK 交给系统安装器（SAF，不需要 FileProvider）
 *
 * 之所以不自己拼 file:// 去分享：API 24 起会抛 FileUriExposedException，
 * 而 SAF 返回的 content:// 带临时读权限，安装器能直接读。
 */
class StorageBridge(
    private val activity: Activity,
    private val channel: MethodChannel,
) : MethodChannel.MethodCallHandler {

    private var pendingResult: MethodChannel.Result? = null
    private var pendingImportTarget: String? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "exportZip" -> {
                val source = call.argument<String>("sourceDir")
                val name = call.argument<String>("name") ?: "projects"
                if (source == null) {
                    result.error("no_source", "缺少工程目录", null)
                    return
                }
                try {
                    result.success(exportZip(File(source), name))
                } catch (error: Exception) {
                    Log.e(TAG, "导出失败", error)
                    result.error("export_failed", error.message ?: error.toString(), null)
                }
            }

            "importZip" -> {
                // 恢复工程：选一个之前「导出到下载」的 zip，解压回工程目录。
                // 换签名重装、换设备、误删之后都靠它把工程拿回来。
                if (pendingResult != null) {
                    result.error("busy", "已经有一个选择器在等待结果", null)
                    return
                }
                val target = call.argument<String>("targetDir")
                if (target.isNullOrBlank()) {
                    result.error("no_target", "缺少目标目录", null)
                    return
                }
                pendingImportTarget = target
                pendingResult = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "*/*"
                    putExtra(
                        Intent.EXTRA_MIME_TYPES,
                        arrayOf("application/zip", "application/octet-stream"),
                    )
                }
                try {
                    activity.startActivityForResult(intent, REQUEST_PICK_ZIP)
                } catch (error: Exception) {
                    pendingResult = null
                    pendingImportTarget = null
                    result.error("no_file_picker", error.message ?: error.toString(), null)
                }
            }

            "openDownloads" -> {
                try {
                    val intent = Intent(android.app.DownloadManager.ACTION_VIEW_DOWNLOADS)
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    activity.startActivity(intent)
                    result.success(true)
                } catch (error: Exception) {
                    result.error("no_downloads_ui", error.message ?: error.toString(), null)
                }
            }

            // ---------- 崩溃/会话日志（诊断闪退用） ----------
            "mark" -> {
                // 每次调用往 diag/session.log 追加一行，进程被系统杀掉时它还在磁盘上
                val kind = call.argument<String>("kind") ?: "?"
                val detail = call.argument<String>("detail") ?: ""
                try {
                    Diag.append(activity, kind, "${detail}  ${Diag.memSummary()}")
                    result.success(true)
                } catch (error: Exception) {
                    result.error("mark_failed", error.message ?: error.toString(), null)
                }
            }

            "readLog" -> {
                try {
                    result.success(Diag.read(activity))
                } catch (error: Exception) {
                    result.error("read_failed", error.message ?: error.toString(), null)
                }
            }

            "diagDir" -> {
                result.success(Diag.dir(activity).absolutePath)
            }

            "memInfo" -> {
                result.success(Diag.memInfo())
            }

            "openUrl" -> {
                val url = call.argument<String>("url")
                if (url == null) {
                    result.error("no_url", "缺少 url", null)
                    return
                }
                try {
                    val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                    intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    activity.startActivity(intent)
                    result.success(true)
                } catch (error: Exception) {
                    result.error("no_browser", error.message ?: error.toString(), null)
                }
            }

            "pickApk" -> {
                if (pendingResult != null) {
                    result.error("busy", "已经有一个选择器在等待结果", null)
                    return
                }
                pendingResult = result
                val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/vnd.android.package-archive"
                }
                try {
                    activity.startActivityForResult(intent, REQUEST_PICK_APK)
                } catch (error: Exception) {
                    pendingResult = null
                    result.error("no_file_picker", error.message ?: error.toString(), null)
                }
            }

            "installApk" -> {
                // 自动更新的落地路径：APK 已经由 Dart 下到 cache/updates/ 下，
                // 这里只负责把 file:// 换成 content://（Android 7+ 不允许直接传
                // file:// 给安装器，会抛 FileUriExposedException）并交给系统安装器。
                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.error("no_path", "缺少 path", null)
                    return
                }
                try {
                    val file = File(path)
                    if (!file.isFile) {
                        result.error("not_found", "安装包不存在：$path", null)
                        return
                    }
                    val uri = androidx.core.content.FileProvider.getUriForFile(
                        activity,
                        "${activity.packageName}.fileprovider",
                        file,
                    )
                    installPackage(uri)
                    result.success(true)
                } catch (error: Exception) {
                    result.error("install_failed", error.message ?: error.toString(), null)
                }
            }

            "installFromUri" -> {
                val text = call.argument<String>("uri")
                if (text == null) {
                    result.error("no_uri", "缺少 uri", null)
                    return
                }
                try {
                    installPackage(Uri.parse(text))
                    result.success(true)
                } catch (error: Exception) {
                    result.error("install_failed", error.message ?: error.toString(), null)
                }
            }

            else -> result.notImplemented()
        }
    }

    /** 供 MainActivity 转发 onActivityResult。 */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode == REQUEST_PICK_ZIP) {
            val pending = pendingResult
            val target = pendingImportTarget
            pendingResult = null
            pendingImportTarget = null
            if (pending == null) {
                return true
            }
            if (resultCode != Activity.RESULT_OK || data?.data == null || target == null) {
                pending.success(mapOf("cancelled" to true))
                return true
            }
            return try {
                pending.success(importZip(data.data!!, target))
                true
            } catch (error: Exception) {
                Log.e(TAG, "恢复失败", error)
                pending.error("import_failed", error.message ?: error.toString(), null)
                true
            }
        }
        if (requestCode != REQUEST_PICK_APK) {
            return false
        }
        val pending = pendingResult
        pendingResult = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            pending?.success(mapOf("cancelled" to true))
            return true
        }
        val uri = data.data!!
        return try {
            // 交给系统安装器；安装器自己能读这个 content://（我们带了读权限）
            installPackage(uri)
            pending?.success(mapOf("cancelled" to false, "uri" to uri.toString()))
            true
        } catch (error: Exception) {
            pending?.error("install_failed", error.message ?: error.toString(), null)
            true
        }
    }

    private fun installPackage(uri: Uri) {
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        activity.startActivity(intent)
    }

    /**
     * 把 [source] 整个目录打成 zip 写进系统「下载」目录下的 CodePad 文件夹。
     *
     * Android 10+ 走 MediaStore，不需要 WRITE_EXTERNAL_STORAGE；
     * 老系统退回到应用自己的外部目录（无需权限，但卸载会被清掉）。
     */
    private fun exportZip(source: File, name: String): Map<String, Any?> {
        if (!source.exists()) {
            throw IllegalStateException("工程目录不存在：${source.absolutePath}")
        }
        val stamp = SimpleDateFormat("yyyyMMdd-HHmm", Locale.US).format(Date())
        val fileName = "$name-$stamp.zip"
        // 计数放在数组里，lambda 才能改
        val counter = intArrayOf(0)
        val writeCounted: (java.io.OutputStream) -> Unit = { output ->
            ZipOutputStream(output).use { zip ->
                source.walkTopDown().forEach { file ->
                    if (file.isFile) {
                        counter[0]++
                        val relative = file.absolutePath
                            .removePrefix(source.absolutePath)
                            .trimStart(File.separatorChar)
                        zip.putNextEntry(ZipEntry("$name/$relative"))
                        file.inputStream().use { input -> input.copyTo(zip) }
                        zip.closeEntry()
                    }
                }
            }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, "application/zip")
                put(MediaStore.Downloads.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/CodePad")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = activity.contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("无法在「下载」里创建文件")
            resolver.openOutputStream(uri)?.use { writeCounted(it) }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            return mapOf(
                "path" to "Download/CodePad/$fileName",
                "uri" to uri.toString(),
                "fileCount" to counter[0],
            )
        }

        val dir = File(
            activity.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS),
            "CodePad",
        )
        dir.mkdirs()
        val target = File(dir, fileName)
        FileOutputStream(target).use { writeCounted(it) }
        return mapOf(
            "path" to target.absolutePath,
            "uri" to Uri.fromFile(target).toString(),
            "fileCount" to counter[0],
        )
    }

    /**
     * 把 [uri] 指向的 zip 解压进 [targetDir]。
     *
     * 导出时的目录布局是 `<zip 名>/<相对路径>`（例如
     * `CodePad-projects/projects/p-123/files/main.c`），所以这里剥掉第一层，
     * 剩下的 `projects/...` 正好落回 `<应用目录>/CodePad/` 下。
     * 只写 `targetDir` 之内的路径（防 zip 里的 `../` 越界）。
     */
    private fun importZip(uri: Uri, targetDir: String): Map<String, Any?> {
        val root = File(targetDir)
        if (!root.exists()) {
            root.mkdirs()
        }
        val rootPath = root.canonicalPath + File.separator
        var count = 0
        activity.contentResolver.openInputStream(uri)?.use { input ->
            unzip(input, root, rootPath) { count++ }
        } ?: throw IllegalStateException("读不到这个文件")
        return mapOf(
            "cancelled" to false,
            "fileCount" to count,
            "targetDir" to root.absolutePath,
        )
    }

    private fun unzip(
        input: InputStream,
        root: File,
        rootPath: String,
        onFile: () -> Unit,
    ) {
        ZipInputStream(input).use { zip ->
            while (true) {
                val entry = zip.nextEntry ?: break
                if (entry.isDirectory) {
                    zip.closeEntry()
                    continue
                }
                // 去掉 zip 名那一层
                val slash = entry.name.indexOf('/')
                val name = if (slash > 0) entry.name.substring(slash + 1) else entry.name
                if (name.isNotEmpty()) {
                    val out = File(root, name)
                    if (out.canonicalPath.startsWith(rootPath)) {
                        out.parentFile?.mkdirs()
                        FileOutputStream(out).use { output -> zip.copyTo(output) }
                        onFile()
                    }
                }
                zip.closeEntry()
            }
        }
    }

    private companion object {
        const val TAG = "CodePadStorage"
        const val REQUEST_PICK_APK = 4711
        const val REQUEST_PICK_ZIP = 4712
    }
}

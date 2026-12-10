import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../constants/app_constants.dart';
import 'github_release.dart';
import 'update_checker.dart';
import 'update_info.dart';

/// 下载结果。
class DownloadResult {
  const DownloadResult({this.file, this.error, this.bytes = 0});

  /// 下载完成的 APK 文件（成功时非空）。
  final File? file;

  /// 失败说明（成功时为空）。
  final String? error;

  /// 实际写下的字节数。
  final int bytes;

  bool get ok => file != null && error == null;
}

/// 自动更新：查最新版本 + 下载 APK。
///
/// 默认源是 **GitHub Releases**（`releases/latest`），用户什么都不用配；
/// 设置里填了自定义清单地址时，仍然优先用那份清单（给自建服务器留口子）。
///
/// 设计底线：任何一步失败都只返回一句能看懂的话，绝不抛异常到界面，
/// 更不能影响正在编辑的工程。
class UpdateService {
  UpdateService({
    this.currentVersion = AppConstants.version,
    this.timeout = const Duration(seconds: 20),
    this.latestApi = kGithubLatestReleaseApi,
  });

  final String currentVersion;
  final Duration timeout;
  final String latestApi;

  /// 查最新版本。
  ///
  /// [manifestUrl] 非空走自定义清单；为空走 GitHub Releases。
  Future<UpdateCheckResult> checkLatest({String manifestUrl = ''}) async {
    if (manifestUrl.trim().isNotEmpty) {
      return UpdateChecker(currentVersion: currentVersion, timeout: timeout)
          .check(manifestUrl);
    }
    return _checkGithub();
  }

  Future<UpdateCheckResult> _checkGithub() async {
    final HttpClient client = HttpClient()..connectionTimeout = timeout;
    try {
      final HttpClientRequest request =
          await client.getUrl(Uri.parse(latestApi)).timeout(timeout);
      request.headers
        ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
        ..set(HttpHeaders.userAgentHeader, 'CodePad/$currentVersion');
      final HttpClientResponse response =
          await request.close().timeout(timeout);
      if (response.statusCode == HttpStatus.notFound) {
        return UpdateCheckResult(
          currentVersion: currentVersion,
          error: '仓库还没有发布任何版本',
        );
      }
      if (response.statusCode != HttpStatus.ok) {
        return UpdateCheckResult(
          currentVersion: currentVersion,
          error: 'GitHub 返回 ${response.statusCode}'
              '${response.statusCode == 403 ? '（可能被限流，稍后再试）' : ''}',
        );
      }
      final String body =
          await response.transform(utf8.decoder).join().timeout(timeout);
      final UpdateInfo? info = parseGithubRelease(jsonDecode(body));
      if (info == null) {
        return UpdateCheckResult(
          currentVersion: currentVersion,
          error: '最新发布里没有可下载的 APK',
        );
      }
      if (!isNewerVersion(info.version, currentVersion)) {
        return UpdateCheckResult(currentVersion: currentVersion);
      }
      return UpdateCheckResult(update: info, currentVersion: currentVersion);
    } on SocketException {
      return UpdateCheckResult(
        currentVersion: currentVersion,
        error: '连不上 GitHub（检查网络或代理）',
      );
    } on TimeoutException {
      return UpdateCheckResult(
        currentVersion: currentVersion,
        error: '连接 GitHub 超时（稍后再试）',
      );
    } on Object catch (error) {
      return UpdateCheckResult(
        currentVersion: currentVersion,
        error: '检查更新失败：$error',
      );
    } finally {
      client.close(force: true);
    }
  }

  /// 把 [info] 的 APK 下到 [destPath]。
  ///
  /// [onProgress] 会带着「已下载 / 总字节」回调（总字节未知时为 0）。
  /// [isCancelled] 返回 true 时立即中止并删掉半截文件。
  Future<DownloadResult> download(
    UpdateInfo info, {
    required String destPath,
    void Function(int received, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final HttpClient client = HttpClient()
      ..connectionTimeout = timeout
      ..autoUncompress = false;
    final File file = File(destPath);
    IOSink? sink;
    try {
      final HttpClientRequest request = await client
          .getUrl(Uri.parse(info.url))
          .timeout(timeout);
      request.headers.set(HttpHeaders.userAgentHeader, 'CodePad/$currentVersion');
      final HttpClientResponse response =
          await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok) {
        return DownloadResult(error: '下载失败：HTTP ${response.statusCode}');
      }
      final int total = response.contentLength > 0
          ? response.contentLength
          : (info.size > 0 ? info.size : 0);

      if (await file.exists()) {
        await file.delete();
      }
      await file.parent.create(recursive: true);
      final IOSink out = file.openWrite();
      sink = out;
      int received = 0;
      await for (final List<int> chunk in response) {
        if (isCancelled?.call() ?? false) {
          await out.close();
          sink = null;
          await _deleteQuietly(file);
          return const DownloadResult(error: '已取消下载');
        }
        out.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await out.flush();
      await out.close();
      sink = null;

      if (info.size > 0 && received != info.size) {
        await _deleteQuietly(file);
        return DownloadResult(error: '下载不完整（$received / ${info.size} 字节）');
      }
      if (!await _looksLikeZip(file)) {
        await _deleteQuietly(file);
        return const DownloadResult(error: '下载的文件不是 APK（可能被代理拦了）');
      }
      return DownloadResult(file: file, bytes: received);
    } on SocketException {
      await _deleteQuietly(file);
      return const DownloadResult(error: '下载中断：连不上服务器');
    } on TimeoutException {
      await _deleteQuietly(file);
      return const DownloadResult(error: '下载超时');
    } on Object catch (error) {
      await _deleteQuietly(file);
      return DownloadResult(error: '下载失败：$error');
    } finally {
      try {
        await sink?.close();
      } on Object {
        // 已经关了或者写失败，忽略
      }
      client.close(force: true);
    }
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } on Object {
      // 删除失败不影响结论
    }
  }

  /// APK 是 zip，头两个字节应为 `PK`。用来挡掉「代理返回 HTML 错误页」的情况。
  Future<bool> _looksLikeZip(File file) async {
    try {
      final RandomAccessFile handle = await file.open();
      try {
        final List<int> head = await handle.read(2);
        return head.length == 2 && head[0] == 0x50 && head[1] == 0x4B;
      } finally {
        await handle.close();
      }
    } on Object {
      return false;
    }
  }
}
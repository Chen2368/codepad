import 'dart:convert';
import 'dart:io';

import 'package:codepad/core/update/update_checker.dart';
import 'package:codepad/core/update/update_info.dart';
import 'package:codepad/core/update/update_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 起一个本地 HTTP 服务当「GitHub」，把检查更新与下载整条链路跑通。
void main() {
  late HttpServer server;
  late String base;

  final List<int> apkBytes = <int>[0x50, 0x4B, 0x03, 0x04, ...List<int>.filled(2000, 7)];

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://${server.address.host}:${server.port}';
    server.listen((HttpRequest request) async {
      final String path = request.uri.path;
      if (path == '/releases/latest') {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(<String, Object?>{
          'tag_name': 'v9.9.9',
          'draft': false,
          'prerelease': false,
          'body': '修好了自动更新',
          'html_url': '$base/releases/tag/v9.9.9',
          'assets': <Map<String, Object?>>[
            <String, Object?>{
              'name': 'CodePad-9.9.9.apk',
              'size': apkBytes.length,
              'browser_download_url': '$base/download/CodePad-9.9.9.apk',
              'digest': 'sha256:ffff',
            },
          ],
        }));
        await request.response.close();
        return;
      }
      if (path == '/download/CodePad-9.9.9.apk') {
        request.response.headers.contentType = ContentType.binary;
        request.response.add(apkBytes);
        await request.response.close();
        return;
      }
      if (path == '/download/truncated.apk') {
        request.response.headers.contentType = ContentType.binary;
        // 声称 5000 字节，只给 10 字节
        request.response.headers.contentLength = 5000;
        request.response.add(List<int>.filled(10, 1));
        await request.response.close();
        return;
      }
      if (path == '/download/html.apk') {
        request.response.headers.contentType = ContentType.html;
        request.response.write('<html>proxy error</html>');
        await request.response.close();
        return;
      }
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
  });

  test('checkLatest 走 GitHub：有新版本时带出 APK 地址与说明', () async {
    final UpdateService service = UpdateService(
      currentVersion: '1.19.4',
      latestApi: '$base/releases/latest',
    );
    final UpdateCheckResult result = await service.checkLatest();

    expect(result.error, isNull);
    expect(result.update, isNotNull);
    expect(result.update!.version, '9.9.9');
    expect(result.update!.notes, contains('自动更新'));
    expect(result.update!.size, apkBytes.length);
  });

  test('checkLatest 当前版本更新时不算更新', () async {
    final UpdateService service = UpdateService(
      currentVersion: '9.9.9',
      latestApi: '$base/releases/latest',
    );
    final UpdateCheckResult result = await service.checkLatest();
    expect(result.update, isNull);
    expect(result.upToDate, isTrue);
  });

  test('checkLatest 遇到 404 给一句人话', () async {
    final UpdateService service = UpdateService(
      currentVersion: '1.0.0',
      latestApi: '$base/nothing-here',
    );
    final UpdateCheckResult result = await service.checkLatest();
    expect(result.update, isNull);
    expect(result.error, isNotNull);
  });

  test('download 写出完整文件并回推进度', () async {
    final Directory dir = await Directory.systemTemp.createTemp('codepad-dl');
    addTearDown(() => dir.delete(recursive: true));

    final UpdateService service = UpdateService(currentVersion: '1.19.4');
    final UpdateInfo info = UpdateInfo(
      version: '9.9.9',
      url: '$base/download/CodePad-9.9.9.apk',
      size: apkBytes.length,
    );

    final List<int> progress = <int>[];
    final DownloadResult result = await service.download(
      info,
      destPath: '${dir.path}/CodePad-9.9.9.apk',
      onProgress: (int received, int total) {
        expect(total, apkBytes.length);
        progress.add(received);
      },
    );

    expect(result.ok, isTrue);
    expect(result.bytes, apkBytes.length);
    expect(await result.file!.readAsBytes(), apkBytes);
    expect(progress, isNotEmpty);
    expect(progress.last, apkBytes.length);
  });

  test('download 拒绝不是 zip 的内容（代理错误页）', () async {
    final Directory dir = await Directory.systemTemp.createTemp('codepad-dl');
    addTearDown(() => dir.delete(recursive: true));

    final UpdateService service = UpdateService(currentVersion: '1.19.4');
    final DownloadResult result = await service.download(
      UpdateInfo(version: '9.9.9', url: '$base/download/html.apk'),
      destPath: '${dir.path}/bad.apk',
    );

    expect(result.ok, isFalse);
    expect(result.error, contains('不是 APK'));
    expect(await File('${dir.path}/bad.apk').exists(), isFalse);
  });

  test('download 会取消并删掉半截文件', () async {
    final Directory dir = await Directory.systemTemp.createTemp('codepad-dl');
    addTearDown(() => dir.delete(recursive: true));

    final UpdateService service = UpdateService(currentVersion: '1.19.4');
    final DownloadResult result = await service.download(
      UpdateInfo(version: '9.9.9', url: '$base/download/CodePad-9.9.9.apk'),
      destPath: '${dir.path}/cancel.apk',
      isCancelled: () => true,
    );

    expect(result.ok, isFalse);
    expect(result.error, contains('取消'));
    expect(await File('${dir.path}/cancel.apk').exists(), isFalse);
  });
}
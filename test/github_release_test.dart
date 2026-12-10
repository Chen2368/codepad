import 'dart:convert';

import 'package:codepad/core/update/github_release.dart';
import 'package:codepad/core/update/update_info.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _release({
  String tag = 'v1.20.0',
  bool draft = false,
  bool prerelease = false,
  String body = '',
  List<Map<String, Object?>>? assets,
}) {
  return <String, Object?>{
    'tag_name': tag,
    'draft': draft,
    'prerelease': prerelease,
    'body': body,
    'html_url': 'https://github.com/Chen2368/codepad/releases/tag/$tag',
    'assets': assets ??
        <Map<String, Object?>>[
          <String, Object?>{
            'name': 'CodePad-1.20.0-release-arm64.apk',
            'size': 21234567,
            'browser_download_url':
                'https://github.com/Chen2368/codepad/releases/download/$tag/CodePad-1.20.0-release-arm64.apk',
            'digest': 'sha256:abc123',
          },
        ],
  };
}

void main() {
  group('parseGithubRelease', () {
    test('取版本号、APK、大小与摘要', () {
      final UpdateInfo? info = parseGithubRelease(_release());

      expect(info, isNotNull);
      expect(info!.version, '1.20.0');
      expect(info.size, 21234567);
      expect(info.sha256, 'sha256:abc123');
      expect(info.assetName, 'CodePad-1.20.0-release-arm64.apk');
      expect(info.url, contains('/download/v1.20.0/'));
      expect(info.pageUrl, contains('/releases/tag/v1.20.0'));
    });

    test('tag 没有 v 前缀也能解析', () {
      final UpdateInfo? info = parseGithubRelease(_release(tag: '1.20.1'));
      expect(info!.version, '1.20.1');
    });

    test('草稿与预发布都跳过', () {
      expect(parseGithubRelease(_release(draft: true)), isNull);
      expect(parseGithubRelease(_release(prerelease: true)), isNull);
    });

    test('没有 apk 资产时返回 null', () {
      final UpdateInfo? info = parseGithubRelease(_release(assets: <Map<String, Object?>>[
        <String, Object?>{
          'name': 'codepad-source.zip',
          'size': 100,
          'browser_download_url': 'https://example.com/source.zip',
        },
      ]));
      expect(info, isNull);
    });

    test('不是 JSON 对象时返回 null', () {
      expect(parseGithubRelease(jsonDecode('[1,2,3]')), isNull);
      expect(parseGithubRelease(null), isNull);
      expect(parseGithubRelease('nope'), isNull);
    });

    test('说明被压成纯文本短句', () {
      final UpdateInfo? info = parseGithubRelease(_release(
        body: '> ## 1.20.0\n\n'
            '| 变更 | 说明 |\n'
            '| --- | --- |\n'
            '| 自动更新 | 下载后直接装 |\n\n'
            '加了一条 **自动更新** 链路，见 [说明](https://example.com)。\n',
      ));
      expect(info!.notes, contains('1.20.0'));
      expect(info.notes, contains('自动更新'));
      expect(info.notes, isNot(contains('|')));
      expect(info.notes, isNot(contains('http')));
    });
  });
}
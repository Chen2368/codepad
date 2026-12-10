import 'update_info.dart';

/// GitHub Releases API：本仓库的最新发布。
///
/// 自动更新默认走这里，用户不用再手填清单地址。
const String kGithubLatestReleaseApi =
    'https://api.github.com/repos/Chen2368/codepad/releases/latest';

/// 从 `releases/latest` 的 JSON 里取出更新信息。
///
/// 规则：
/// - `draft` / `prerelease` 直接忽略（不把测试包推给用户）；
/// - 版本号取 `tag_name` 去掉开头的 `v`；
/// - 下载地址取第一个 `.apk` 资产的 `browser_download_url`，
///   没有 APK 资产就当没有可下载的更新（返回 null）；
/// - 说明取 `body`，压成几行短句（对话框里不滚成一大片）。
UpdateInfo? parseGithubRelease(Object? json) {
  if (json is! Map) {
    return null;
  }
  if (json['draft'] == true || json['prerelease'] == true) {
    return null;
  }
  final Object? tag = json['tag_name'];
  if (tag is! String || tag.trim().isEmpty) {
    return null;
  }

  String url = '';
  String name = '';
  int size = 0;
  String digest = '';
  final Object? assets = json['assets'];
  if (assets is List) {
    for (final Object? asset in assets) {
      if (asset is! Map) {
        continue;
      }
      final Object? assetName = asset['name'];
      if (assetName is! String || !assetName.toLowerCase().endsWith('.apk')) {
        continue;
      }
      url = (asset['browser_download_url'] as String?) ?? '';
      name = assetName;
      size = (asset['size'] as num?)?.toInt() ?? 0;
      digest = (asset['digest'] as String?) ?? '';
      break;
    }
  }
  if (url.isEmpty) {
    return null;
  }

  final Object? body = json['body'];
  return UpdateInfo(
    version: tag.trim().replaceFirst(RegExp('^[vV]'), ''),
    url: url,
    notes: clipReleaseNotes(body is String ? body : ''),
    size: size,
    sha256: digest,
    pageUrl: (json['html_url'] as String?) ?? '',
    assetName: name,
  );
}

/// 把 Release 说明压成「几行、最多 240 字」的短摘要。
///
/// 版本记录里常带表格、链接、分隔线，原样塞进对话框会很难看，
/// 这里只留正文行，去掉 `|` 表格行与图片/链接语法。
String clipReleaseNotes(String body, {int maxChars = 240}) {
  final List<String> lines = <String>[];
  for (final String raw in body.split('\n')) {
    String line = raw.trim();
    if (line.isEmpty || line.startsWith('---') || line.startsWith('|')) {
      continue;
    }
    line = line.replaceAll(RegExp(r'^[>#*\-\s]+'), '');
    line = line.replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '');
    line = line.replaceAll(RegExp(r'\[([^\]]*)\]\([^)]*\)'), r'$1');
    line = line.replaceAll('**', '').replaceAll('`', '');
    line = line.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (line.isEmpty) {
      continue;
    }
    lines.add(line);
    if (lines.length >= 6) {
      break;
    }
  }
  String text = lines.join('\n');
  if (text.length > maxChars) {
    text = '${text.substring(0, maxChars)}…';
  }
  return text;
}
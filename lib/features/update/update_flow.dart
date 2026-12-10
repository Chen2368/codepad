import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/constants/app_constants.dart';
import '../../core/update/update_checker.dart';
import '../../core/update/update_info.dart';
import '../../core/update/update_service.dart';
import '../../runtime/storage_bridge.dart';

/// 「下载新版本 → 交给系统安装器」一条龙。
///
/// 界面里只有这一个入口，设置页和首页自动检查都调它：
/// 1. 弹一个不可取消的进度对话框（可点「取消下载」）；
/// 2. 下到 `cache/updates/`，校验大小与 `PK` 头；
/// 3. 交给系统安装器，接着用户按系统的「安装」即可。
Future<void> runUpdateFlow(
  BuildContext context,
  UpdateInfo info, {
  UpdateService? service,
  StorageBridge? bridge,
}) async {
  final UpdateService updater = service ?? UpdateService();
  final StorageBridge storage = bridge ?? StorageBridge();

  String destPath;
  try {
    final Directory temp = await getTemporaryDirectory();
    final Directory dir = Directory('${temp.path}${Platform.pathSeparator}updates');
    final String fileName = info.assetName.isNotEmpty
        ? info.assetName
        : 'CodePad-${info.version}.apk';
    destPath = '${dir.path}${Platform.pathSeparator}$fileName';
  } on Object catch (error) {
    if (context.mounted) {
      await _showInstallProblem(context, '拿不到临时目录：$error');
    }
    return;
  }
  if (!context.mounted) {
    return;
  }

  final DownloadResult? result = await showDialog<DownloadResult>(
    context: context,
    barrierDismissible: false,
    builder: (BuildContext context) => _DownloadDialog(
      service: updater,
      info: info,
      destPath: destPath,
    ),
  );
  if (result == null || !context.mounted) {
    return;
  }
  if (!result.ok) {
    await _showInstallProblem(context, result.error ?? '下载失败');
    return;
  }

  final bool? installed = await storage.installApk(result.file!.path);
  if (!context.mounted) {
    return;
  }
  if (installed == null) {
    await _showInstallProblem(
      context,
      '当前环境不支持自动安装（桌面端仅供预览）。\n安装包在：${result.file!.path}',
    );
    return;
  }
  if (installed == false) {
    await _showInstallProblem(
      context,
      '系统没有接受安装请求。请在系统设置里允许 CodePad「安装未知应用」后再试。',
    );
    return;
  }
  // 系统的安装界面已经起来了，这里不再打扰。
}

/// 「发现新版本」对话框：确认后直接进入下载安装流程。
///
/// 设置页和首页自动检查共用这一份，避免两处文案/行为不一致。
/// 返回 true 表示用户选择了更新（已经走过下载安装流程）。
Future<bool> confirmUpdate(
  BuildContext context,
  UpdateInfo info, {
  StorageBridge? bridge,
  UpdateService? service,
}) async {
  final bool? start = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) => AlertDialog(
      title: Text('发现新版本 v${info.version}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Text('当前版本 v${AppConstants.version}'),
          if (info.notes.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              info.notes,
              style: const TextStyle(fontSize: 12.5, height: 1.5),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            info.size > 0
                ? '安装包 ${_formatBytes(info.size)}。点「下载并安装」后会直接下载'
                    '并打开系统安装界面，装完就是新版本。'
                : '点「下载并安装」后会直接下载并打开系统安装界面。',
            style: TextStyle(
              fontSize: 11.5,
              color: Theme.of(dialogContext).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('以后再说'),
        ),
        FilledButton.icon(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          icon: const Icon(Icons.system_update_alt, size: 17),
          label: const Text('下载并安装'),
        ),
      ],
    ),
  );
  if (start != true) {
    return false;
  }
  if (!context.mounted) {
    return false;
  }
  await runUpdateFlow(context, info, service: service, bridge: bridge);
  return true;
}

Future<void> _showInstallProblem(BuildContext context, String message) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: const Text('自动更新没完成'),
      content: Text(message),
      actions: <Widget>[
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}

class _DownloadDialog extends StatefulWidget {
  const _DownloadDialog({
    required this.service,
    required this.info,
    required this.destPath,
  });

  final UpdateService service;
  final UpdateInfo info;
  final String destPath;

  @override
  State<_DownloadDialog> createState() => _DownloadDialogState();
}

class _DownloadDialogState extends State<_DownloadDialog> {
  int _received = 0;
  int _total = 0;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    _total = widget.info.size;
    _start();
  }

  Future<void> _start() async {
    final DownloadResult result = await widget.service.download(
      widget.info,
      destPath: widget.destPath,
      onProgress: (int received, int total) {
        if (!mounted) {
          return;
        }
        setState(() {
          _received = received;
          if (total > 0) {
            _total = total;
          }
        });
      },
      isCancelled: () => _cancelled,
    );
    if (!mounted) {
      return;
    }
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final double progress =
        _total > 0 ? (_received / _total).clamp(0.0, 1.0).toDouble() : 0.0;
    final String amount = '${_formatBytes(_received)}'
        '${_total > 0 ? ' / ${_formatBytes(_total)}' : ''}';

    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text('正在下载 v${widget.info.version}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            LinearProgressIndicator(
              value: _total > 0 ? progress : null,
              minHeight: 6,
            ),
            const SizedBox(height: 10),
            Text(amount, style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 6),
            Text(
              '下载完成后会自动打开系统安装界面。',
              style: TextStyle(
                fontSize: 11.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => setState(() => _cancelled = true),
            child: const Text('取消下载'),
          ),
        ],
      ),
    );
  }
}

String _formatBytes(int bytes) {
  if (bytes < 1024) {
    return '$bytes B';
  }
  final double kb = bytes / 1024;
  if (kb < 1024) {
    return '${kb.toStringAsFixed(0)} KB';
  }
  final double mb = kb / 1024;
  return '${mb.toStringAsFixed(1)} MB';
}

/// 供设置页 / 首页复用：查一次有没有新版本。
Future<UpdateCheckResult> checkForUpdate({String manifestUrl = ''}) {
  return UpdateService(currentVersion: AppConstants.version)
      .checkLatest(manifestUrl: manifestUrl);
}
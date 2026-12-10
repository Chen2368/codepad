import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/constants/app_constants.dart';
import '../../core/settings/settings_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../core/update/update_checker.dart';
import '../../core/update/update_info.dart';
import '../../core/update/update_service.dart';
import '../../runtime/storage_bridge.dart';
import '../update/update_flow.dart';

/// 设置页的「存储与更新」分区。
///
/// 回答三件常被问到的事：
/// 1. 我的程序存在哪（显示真实路径 + 一键复制）；
/// 2. 怎么把它拿出来（打包到系统「下载」）；
/// 3. 怎么更新（可配置清单地址检查；不方便时直接选本地 APK 安装）。
class StorageUpdateSection extends StatefulWidget {
  const StorageUpdateSection({
    super.key,
    required this.settings,
    this.bridge,
    this.service,
    this.documentsPath,
  });

  final SettingsController settings;

  /// 测试可注入；默认走真实 channel。
  final StorageBridge? bridge;

  /// 测试可注入；默认走真实的 GitHub 检查。
  final UpdateService? service;

  /// 测试可注入的应用文档目录；真机留空，走 path_provider。
  final String? documentsPath;

  @override
  State<StorageUpdateSection> createState() => _StorageUpdateSectionState();
}

class _StorageUpdateSectionState extends State<StorageUpdateSection> {
  late final StorageBridge _bridge = widget.bridge ?? StorageBridge();
  late final UpdateService _service =
      widget.service ?? UpdateService(currentVersion: AppConstants.version);
  late final TextEditingController _urlController =
      TextEditingController(text: widget.settings.updateUrl);

  String? _projectsPath;

  /// `<应用目录>/CodePad`：恢复 zip 时解压到这里（zip 里第一层是项目名，
  /// 剥掉后正好剩下 `projects/<id>/…`）。
  String? _dataPath;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadProjectsPath();
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _loadProjectsPath() async {
    try {
      final String base =
          widget.documentsPath ?? (await getApplicationDocumentsDirectory()).path;
      final String data = p.join(base, 'CodePad');
      if (mounted) {
        setState(() {
          _projectsPath = p.join(data, 'projects');
          _dataPath = data;
        });
      }
    } on Object {
      // 桌面/测试环境拿不到应用目录，界面显示「未知」即可
    }
  }

  void _snack(String message, {String? actionLabel, VoidCallback? onAction}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 4),
          action: actionLabel == null
              ? null
              : SnackBarAction(label: actionLabel, onPressed: onAction ?? () {}),
        ),
      );
  }

  Future<void> _copyPath() async {
    final String? path = _projectsPath;
    if (path == null) {
      _snack('暂时拿不到工程目录');
      return;
    }
    await Clipboard.setData(ClipboardData(text: path));
    _snack('已复制工程目录路径');
  }

  Future<void> _export() async {
    final String? path = _projectsPath;
    if (path == null) {
      _snack('暂时拿不到工程目录');
      return;
    }
    setState(() => _busy = true);
    final ExportResult? result =
        await _bridge.exportProjectsZip(sourceDir: path, name: 'CodePad-projects');
    if (!mounted) {
      return;
    }
    setState(() => _busy = false);
    if (result == null) {
      _snack('导出失败（桌面环境没有这个能力）');
      return;
    }
    _snack(
      '已导出 ${result.fileCount} 个文件到 ${result.path}',
      actionLabel: '打开下载',
      onAction: () => _bridge.openDownloads(),
    );
  }

  Future<void> _import() async {
    final String? target = _dataPath;
    if (target == null) {
      _snack('暂时拿不到工程目录');
      return;
    }
    setState(() => _busy = true);
    final ImportResult? result = await _bridge.importProjectsZip(targetDir: target);
    if (!mounted) {
      return;
    }
    setState(() => _busy = false);
    if (result == null) {
      _snack('恢复失败（桌面环境没有这个能力）');
      return;
    }
    if (result.cancelled) {
      _snack('已取消选择');
      return;
    }
    _snack('已恢复 ${result.fileCount} 个文件，返回列表就能看到工程');
  }

  Future<void> _installFromFile() async {
    setState(() => _busy = true);
    final InstallResult? result = await _bridge.pickAndInstallApk();
    if (!mounted) {
      return;
    }
    setState(() => _busy = false);
    if (result == null) {
      _snack('当前环境不支持安装（桌面端仅供预览）');
      return;
    }
    if (result.cancelled) {
      _snack('已取消选择');
      return;
    }
    _snack('已交给系统安装器，按提示完成安装即可');
  }

  Future<void> _checkUpdate() async {
    setState(() => _busy = true);
    // 留空时走 GitHub Releases（默认源），填了清单就优先用清单。
    final UpdateCheckResult result =
        await _service.checkLatest(manifestUrl: widget.settings.updateUrl);
    if (!mounted) {
      return;
    }
    setState(() => _busy = false);

    if (result.upToDate) {
      _snack('已是最新版本 v${AppConstants.version}');
      return;
    }
    if (result.error != null) {
      await _showError(result.error!);
      return;
    }
    await _showUpdateAvailable(result.update!);
  }

  Future<void> _showError(String message) async {
    return showDialog<void>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('检查更新失败'),
        content: Text(message),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(context).pop();
              _installFromFile();
            },
            icon: const Icon(Icons.folder_open_outlined, size: 17),
            label: const Text('从文件安装'),
          ),
        ],
      ),
    );
  }

  Future<void> _showUpdateAvailable(UpdateInfo info) async {
    await confirmUpdate(context, info, bridge: _bridge);
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          ListTile(
            title: const Text('程序保存位置'),
            subtitle: Text(
              _projectsPath ?? '（读取中…）',
              style: AppTheme.mono(fontSize: 10.5),
            ),
            trailing: IconButton(
              tooltip: '复制路径',
              onPressed: _copyPath,
              icon: const Icon(Icons.copy_all_outlined, size: 18),
            ),
          ),
          Divider(height: 1, color: palette.border),
          ListTile(
            title: const Text('把程序导出到「下载」'),
            subtitle: const Text('打包成 zip，平板的文件管理器里就能看到'),
            trailing: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : IconButton(
                    tooltip: '导出',
                    onPressed: _export,
                    icon: const Icon(Icons.archive_outlined, size: 18),
                  ),
          ),
          Divider(height: 1, color: palette.border),
          ListTile(
            title: const Text('从 zip 恢复工程'),
            subtitle: const Text('选一个之前导出的 zip，解压回工程目录（重装、换机后用它找回代码）'),
            trailing: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : IconButton(
                    tooltip: '恢复',
                    onPressed: _import,
                    icon: const Icon(Icons.unarchive_outlined, size: 18),
                  ),
          ),
          Divider(height: 1, color: palette.border),
          SwitchListTile(
            title: const Text('启动时自动检查更新'),
            subtitle: const Text('开启后启动时静默查一次 GitHub，只在有新版本时弹一次'),
            value: widget.settings.autoCheckUpdate,
            onChanged: widget.settings.setAutoCheckUpdate,
          ),
          Divider(height: 1, color: palette.border),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: TextField(
              controller: _urlController,
              style: const TextStyle(fontSize: 12),
              decoration: const InputDecoration(
                labelText: '自定义更新清单地址（可留空）',
                hintText: '留空 = 默认走 GitHub 最新发布',
              ),
              onSubmitted: (String value) =>
                  widget.settings.setUpdateUrl(value),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              '留空时自动用 GitHub Releases；填了清单优先用清单：'
              '{"version":"0.9.0","url":"APK 地址","notes":"更新说明"}',
              style: TextStyle(fontSize: 10.5, color: palette.textMuted),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            child: Row(
              children: <Widget>[
                TextButton.icon(
                  onPressed: _busy
                      ? null
                      : () {
                          widget.settings.setUpdateUrl(_urlController.text);
                          _snack('更新地址已保存');
                        },
                  icon: const Icon(Icons.save_outlined, size: 16),
                  label: const Text('保存地址'),
                ),
                const Spacer(),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _installFromFile,
                  icon: const Icon(Icons.system_update_alt, size: 16),
                  label: const Text('从文件安装'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _busy ? null : _checkUpdate,
                  icon: const Icon(Icons.refresh, size: 17),
                  label: const Text('检查更新'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

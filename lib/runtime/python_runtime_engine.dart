import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../data/models/program_language.dart';
import '../data/models/run_result.dart';
import '../data/models/source_file.dart';
import 'runtime_engine.dart';

/// Python 运行时引擎：通过 `codepad/python` 通道调用 Chaquopy 嵌入的 CPython。
///
/// 与 C 的差别：C 是**独立子进程**（段错误不会拖垮 App），Python 跑在
/// **App 进程内的后台线程**，所以：
/// - 输出由 Python 侧回调转发（不是读管道）；
/// - 中断靠 Python 的 `settrace` 检查停止标志，而不是杀进程；
/// - `input()` 通过阻塞队列从 Dart 收行（`writeInput`），关闭时送 EOF。
class PythonRuntimeEngine implements RuntimeEngine {
  PythonRuntimeEngine({
    required this.workDir,
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel('codepad/python') {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  final Directory workDir;
  final MethodChannel _channel;

  void Function(String chunk)? _onOutput;
  bool _running = false;

  @override
  ProgramLanguage get language => ProgramLanguage.python;

  @override
  bool get isRunning => _running;

  @override
  bool get supportsInput => true;

  @override
  String buildCommand(SourceFile file) => 'python ${file.fileName}';

  @override
  Future<RunResult> run(
    SourceFile file, {
    void Function(String chunk)? onOutput,
    List<SourceFile> projectFiles = const <SourceFile>[],
    List<String> compilerFlags = const <String>[],
  }) async {
    final Stopwatch watch = Stopwatch()..start();
    _onOutput = onOutput;
    _running = true;

    // 脚本写到临时目录，文件名保留（报错里的路径才认得出来）
    final Directory dir = Directory(p.join(workDir.path, 'py', _slug(file.fileName)));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    await dir.create(recursive: true);

    // 同工程的其它 .py 也写进同一个目录：`import util` / `from util import x`
    // 才有东西可导（运行器会把该目录加进 sys.path）。同名文件后者覆盖前者，
    // 主文件最后写，保证跑的是编辑器里的那一份。
    final Map<String, SourceFile> byName = <String, SourceFile>{};
    for (final SourceFile other in projectFiles) {
      if (other.path.toLowerCase().endsWith('.py')) {
        byName[other.fileName] = other;
      }
    }
    byName[file.fileName] = file;
    for (final SourceFile module in byName.values) {
      await File(p.join(dir.path, module.fileName)).writeAsString(module.content);
    }
    final File script = File(p.join(dir.path, file.fileName));

    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMapMethod<Object?, Object?>('run', <String, Object?>{
        'path': script.path,
        'args': const <String>[],
      });
      watch.stop();

      final int exitCode = (raw?['exitCode'] as int?) ?? -1;
      final bool cancelled = raw?['cancelled'] == true;
      final String? error = raw?['error'] as String?;

      if (error != null && error.isNotEmpty) {
        return RunResult(
          status: RunStatus.failed,
          command: buildCommand(file),
          stderrText: '$error\n',
          exitCode: exitCode,
          duration: watch.elapsed,
        );
      }
      if (cancelled) {
        return RunResult(
          status: RunStatus.cancelled,
          command: buildCommand(file),
          exitCode: exitCode,
          duration: watch.elapsed,
        );
      }
      return RunResult(
        status: exitCode == 0 ? RunStatus.success : RunStatus.failed,
        command: buildCommand(file),
        exitCode: exitCode,
        duration: watch.elapsed,
      );
    } on MissingPluginException {
      return RunResult(
        status: RunStatus.failed,
        command: buildCommand(file),
        stderrText: '当前环境没有 Python 运行时（桌面/测试环境）\n',
        exitCode: -1,
        duration: watch.elapsed,
      );
    } on PlatformException catch (error) {
      return RunResult(
        status: RunStatus.failed,
        command: buildCommand(file),
        stderrText: '${error.message ?? error.code}\n',
        exitCode: -1,
        duration: watch.elapsed,
      );
    } finally {
      _running = false;
      _onOutput = null;
    }
  }

  @override
  Future<bool> writeInput(String text) async {
    try {
      await _channel.invokeMethod<bool>('stdin', <String, Object?>{'text': text});
      return true;
    } on Object {
      return false;
    }
  }

  @override
  Future<bool> closeInput() async {
    try {
      await _channel.invokeMethod<bool>('closeStdin');
      return true;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<bool>('cancel');
    } on Object {
      // 忽略：取消失败不应抛给界面
    }
  }

  @override
  void dispose() {
    _onOutput = null;
    _channel.setMethodCallHandler(null);
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onOutput') {
      final Map<Object?, Object?> args = call.arguments as Map<Object?, Object?>;
      final String text = args['text'] as String? ?? '';
      if (text.isNotEmpty) {
        _onOutput?.call(text);
      }
    }
    return null;
  }

  static String _slug(String name) =>
      name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
}
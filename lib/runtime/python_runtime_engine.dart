import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../data/models/program_language.dart';
import '../data/models/run_result.dart';
import '../data/models/source_file.dart';
import 'runtime_engine.dart';

/// 本 App 期望的 Python 运行器版本，必须与 `codepad_runner.RUNNER_VERSION` 一致。
///
/// 只用在自检里做对照：设备上读到的版本和这个不一样（或读不到），就说明
/// APK 里的 Python 代码没被换掉 —— 这时候改代码、改逻辑都是白费力气。
const String kExpectedRunnerVersion = '1.20.1';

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
    // 同名 MethodChannel 的处理函数是全局唯一的：后创建的实例会顶掉前一个，
    // 于是「谁是属主」决定了输出送到谁 —— 自检临时建的引擎一旦被编辑器实例顶掉，
    // 就会出现「脚本 exit 0，界面一个字都没有」。改成静态广播给所有活着的引擎，
    // 只有正在跑的那个 `_onOutput` 非空，所以不会重复打印。
    _live.add(this);
    _channel.setMethodCallHandler(_dispatch);
  }

  /// 所有还活着的引擎：通道回调广播给它们，谁在跑谁接。
  static final List<PythonRuntimeEngine> _live = <PythonRuntimeEngine>[];

  static Future<dynamic> _dispatch(MethodCall call) async {
    for (final PythonRuntimeEngine engine in List<PythonRuntimeEngine>.of(_live)) {
      engine._handleNativeCall(call);
    }
    return null;
  }

  final Directory workDir;
  final MethodChannel _channel;

  void Function(String chunk)? _onOutput;
  bool _running = false;

  /// 本次运行从通道收到的字符数：为 0 说明回调链断了，要用结果里的兜底输出。
  int _receivedChars = 0;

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
    _receivedChars = 0;

    // 脚本写到临时目录，文件名保留（报错里的路径才认得出来）
    final Directory dir = Directory(p.join(workDir.path, 'py', _slug(file.fileName)));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    await dir.create(recursive: true);

    // 同工程的其它 .py 也写进同一个目录树：`import util` / `from pkg.util import x`
    // 才有东西可导（运行器会把工程根目录加进 sys.path）。路径原样保留，
    // 所以 `pkg/util.py` 就落在 `<dir>/pkg/util.py`，包结构不会被打平。
    // 同名文件后者覆盖前者，主文件最后写，保证跑的是编辑器里的那一份。
    final Map<String, SourceFile> byPath = <String, SourceFile>{};
    for (final SourceFile other in projectFiles) {
      if (other.path.toLowerCase().endsWith('.py')) {
        byPath[_relativePath(other.path)] = other;
      }
    }
    final String mainRelative = _relativePath(file.path);
    byPath[mainRelative] = file;
    for (final MapEntry<String, SourceFile> entry in byPath.entries) {
      final File target = File(p.join(dir.path, entry.key));
      await target.parent.create(recursive: true);
      await target.writeAsString(entry.value.content);
    }
    final File script = File(p.join(dir.path, mainRelative));

    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMapMethod<Object?, Object?>('run', <String, Object?>{
        'path': script.path,
        'args': const <String>[],
        'root': dir.path,
      });
      watch.stop();

      final int exitCode = (raw?['exitCode'] as int?) ?? -1;
      final bool cancelled = raw?['cancelled'] == true;
      final String? error = raw?['error'] as String?;
      // 原生侧兜底带回的输出：通道回调一个字都没送到时（真机上出现过），
      // 用它把内容补上，界面就不会只看到「跑完了，没有输出」。
      final String captured = (raw?['output'] as String?) ?? '';
      if (captured.isNotEmpty && _receivedChars == 0) {
        onOutput?.call(captured);
      }

      if (error != null && error.isNotEmpty) {
        return RunResult(
          status: RunStatus.failed,
          command: buildCommand(file),
          stdoutText: captured,
          stderrText: '$error\n',
          exitCode: exitCode,
          duration: watch.elapsed,
        );
      }
      if (cancelled) {
        return RunResult(
          status: RunStatus.cancelled,
          command: buildCommand(file),
          stdoutText: captured,
          exitCode: exitCode,
          duration: watch.elapsed,
        );
      }
      return RunResult(
        status: exitCode == 0 ? RunStatus.success : RunStatus.failed,
        command: buildCommand(file),
        stdoutText: captured,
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

  /// 问一次原生侧：Python 是否可用、版本多少、**设备上跑的 runner 是哪一版**。
  ///
  /// 自检要用最后一项：升级后如果 runner 还是旧值（或 `missing`），说明
  /// APK 里的 Python 代码没被换掉，问题在安装/缓存，而不是代码本身。
  Future<Map<String, String>> probeRunner() async {
    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMapMethod<Object?, Object?>('probe');
      if (raw == null) {
        return const <String, String>{};
      }
      return <String, String>{
        'available': (raw['available'] == true).toString(),
        'version': (raw['version'] as String?) ?? '',
        'runner': (raw['runner'] as String?) ?? '?',
        'runnerFile': (raw['runnerFile'] as String?) ?? '?',
        'error': (raw['error'] as String?) ?? '',
      };
    } on Object catch (error) {
      return <String, String>{'error': '$error'};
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
    _live.remove(this);
    // 最后一个引擎退场时才摘回调，别把别人的流一起断掉
    if (_live.isEmpty) {
      _channel.setMethodCallHandler(null);
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onOutput') {
      final Map<Object?, Object?> args = call.arguments as Map<Object?, Object?>;
      final String text = args['text'] as String? ?? '';
      if (text.isNotEmpty) {
        _receivedChars += text.length;
        _onOutput?.call(text);
      }
    }
    return null;
  }

  static String _slug(String name) =>
      name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

  /// 工程内相对路径：逐段净化，丢掉 `.` / `..` / 空段，
  /// 保证写文件不会跑到临时目录外面去。
  static String _relativePath(String path) {
    final List<String> parts = <String>[];
    for (final String segment in p.split(path)) {
      if (segment.isEmpty || segment == '.' || segment == '..') {
        continue;
      }
      parts.add(_slug(segment));
    }
    return parts.isEmpty ? 'main.py' : p.joinAll(parts);
  }
}
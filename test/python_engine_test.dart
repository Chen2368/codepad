import 'dart:io';

import 'package:codepad/data/models/program_language.dart';
import 'package:codepad/data/models/run_result.dart';
import 'package:codepad/data/models/source_file.dart';
import 'package:codepad/runtime/python_runtime_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('codepad/python.test');
  late Directory workDir;
  late List<MethodCall> calls;
  late Object? Function(MethodCall call) handler;

  setUp(() async {
    workDir = await Directory.systemTemp.createTemp('codepad_py_');
    calls = <MethodCall>[];
    handler = (MethodCall call) => <String, Object?>{'exitCode': 0};

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      return handler(call);
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (await workDir.exists()) {
      await workDir.delete(recursive: true);
    }
  });

  const SourceFile script = SourceFile(
    path: 'main.py',
    content: 'print("hi")\n',
  );

  test('把脚本写到临时目录并提交给原生侧', () async {
    final PythonRuntimeEngine engine =
        PythonRuntimeEngine(workDir: workDir, channel: channel);
    addTearDown(engine.dispose);

    final RunResult result = await engine.run(script);

    expect(result.status, RunStatus.success);
    expect(result.exitCode, 0);
    final MethodCall run = calls.firstWhere((MethodCall c) => c.method == 'run');
    final Map<Object?, Object?> args = run.arguments as Map<Object?, Object?>;
    final String path = args['path'] as String;
    expect(File(path).existsSync(), isTrue);
    expect(File(path).readAsStringSync(), 'print("hi")\n');
    expect(path, endsWith('main.py'));
  });

  test('原生回调的输出会实时交给 onOutput', () async {
    final PythonRuntimeEngine engine =
        PythonRuntimeEngine(workDir: workDir, channel: channel);
    addTearDown(engine.dispose);

    handler = (MethodCall call) {
      if (call.method == 'run') {
        // 模拟原生侧在运行过程中推送两段输出
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
          channel.name,
          const StandardMethodCodec()
              .encodeMethodCall(const MethodCall('onOutput', <String, Object?>{
            'stream': 'stdout',
            'text': 'hello\n',
          })),
          (ByteData? _) {},
        );
      }
      return <String, Object?>{'exitCode': 0};
    };

    final List<String> chunks = <String>[];
    await engine.run(script, onOutput: chunks.add);

    expect(chunks, contains('hello\n'));
  });

  test('退出码非 0 视为失败', () async {
    handler = (MethodCall call) => <String, Object?>{'exitCode': 1};
    final PythonRuntimeEngine engine =
        PythonRuntimeEngine(workDir: workDir, channel: channel);
    addTearDown(engine.dispose);

    final RunResult result = await engine.run(script);
    expect(result.status, RunStatus.failed);
    expect(result.exitCode, 1);
  });

  test('被取消时状态为 cancelled', () async {
    handler = (MethodCall call) => <String, Object?>{'exitCode': 130, 'cancelled': true};
    final PythonRuntimeEngine engine =
        PythonRuntimeEngine(workDir: workDir, channel: channel);
    addTearDown(engine.dispose);

    final RunResult result = await engine.run(script);
    expect(result.status, RunStatus.cancelled);
  });

  test('stdin / EOF / cancel 会转发到原生侧', () async {
    handler = (MethodCall call) {
      // 这三个方法原生侧返回 bool，其余（run）返回结果 Map
      if (call.method == 'run') {
        return <String, Object?>{'exitCode': 0};
      }
      return true;
    };
    final PythonRuntimeEngine engine =
        PythonRuntimeEngine(workDir: workDir, channel: channel);
    addTearDown(engine.dispose);

    expect(await engine.writeInput('42'), isTrue);
    expect(await engine.closeInput(), isTrue);
    await engine.cancel();

    expect(calls.map((MethodCall c) => c.method),
        containsAll(<String>['stdin', 'closeStdin', 'cancel']));
    final MethodCall stdinCall = calls.firstWhere((MethodCall c) => c.method == 'stdin');
    expect((stdinCall.arguments as Map<Object?, Object?>)['text'], '42');
  });

  test('同工程的其它 .py 一起写进同一目录（import 才找得到）', () async {
    final PythonRuntimeEngine engine =
        PythonRuntimeEngine(workDir: workDir, channel: channel);
    addTearDown(engine.dispose);

    final RunResult result = await engine.run(
      script,
      projectFiles: const <SourceFile>[
        script,
        SourceFile(path: 'util.py', content: 'def add(a, b):\n    return a + b\n'),
        SourceFile(path: 'lib/extra.py', content: 'X = 1\n'),
        SourceFile(path: 'notes.txt', content: '不算 Python 文件\n'),
      ],
    );

    expect(result.status, RunStatus.success);
    final Map<Object?, Object?> runArgs =
        calls.firstWhere((MethodCall c) => c.method == 'run').arguments
            as Map<Object?, Object?>;
    final String dir = File(runArgs['path'] as String).parent.path;

    expect(File('$dir${Platform.pathSeparator}main.py').existsSync(), isTrue);
    expect(File('$dir${Platform.pathSeparator}util.py').existsSync(), isTrue);
    // 子目录结构要原样保留，否则 `import pkg.util` 找不到
    expect(
      File('$dir${Platform.pathSeparator}lib${Platform.pathSeparator}extra.py')
          .existsSync(),
      isTrue,
    );
    expect(File('$dir${Platform.pathSeparator}notes.txt').existsSync(), isFalse);
  });

  test('主文件在子目录里时也保留目录结构，并把工程根目录告诉原生侧', () async {
    final PythonRuntimeEngine engine =
        PythonRuntimeEngine(workDir: workDir, channel: channel);
    addTearDown(engine.dispose);

    await engine.run(
      const SourceFile(path: 'pkg/main.py', content: 'from pkg.util import add\n'),
      projectFiles: const <SourceFile>[
        SourceFile(path: 'pkg/main.py', content: 'from pkg.util import add\n'),
        SourceFile(path: 'pkg/util.py', content: 'def add(a, b):\n    return a + b\n'),
      ],
    );

    final Map<Object?, Object?> args =
        calls.firstWhere((MethodCall c) => c.method == 'run').arguments
            as Map<Object?, Object?>;
    final String script = args['path'] as String;
    expect(script, endsWith('pkg${Platform.pathSeparator}main.py'));
    expect(
      File('${File(script).parent.path}${Platform.pathSeparator}util.py')
          .existsSync(),
      isTrue,
    );
    expect(args['root'], File(script).parent.parent.path);
  });

  test('工程里的 .. 不会写到临时目录外面', () async {
    final PythonRuntimeEngine engine =
        PythonRuntimeEngine(workDir: workDir, channel: channel);
    addTearDown(engine.dispose);

    await engine.run(
      script,
      projectFiles: const <SourceFile>[
        SourceFile(path: '../../evil.py', content: 'print(1)\n'),
      ],
    );

    final Map<Object?, Object?> runArgs =
        calls.firstWhere((MethodCall c) => c.method == 'run').arguments
            as Map<Object?, Object?>;
    final String dir = File(runArgs['path'] as String).parent.path;
    expect(File('$dir${Platform.pathSeparator}evil.py').existsSync(), isTrue);
    expect(
      File(p.join(p.dirname(workDir.path), 'evil.py')).existsSync(),
      isFalse,
    );
  });

  test('主文件与同名兄弟文件冲突时，跑的是编辑器里那份', () async {
    final PythonRuntimeEngine engine =
        PythonRuntimeEngine(workDir: workDir, channel: channel);
    addTearDown(engine.dispose);

    await engine.run(
      script,
      projectFiles: const <SourceFile>[
        SourceFile(path: 'main.py', content: 'print("旧内容")\n'),
      ],
    );

    final Map<Object?, Object?> args =
        calls.firstWhere((MethodCall c) => c.method == 'run').arguments
            as Map<Object?, Object?>;
    expect(File(args['path'] as String).readAsStringSync(), script.content);
  });

  test('语言与命令回显', () {
    final PythonRuntimeEngine engine =
        PythonRuntimeEngine(workDir: workDir, channel: channel);
    addTearDown(engine.dispose);
    expect(engine.language, ProgramLanguage.python);
    expect(engine.supportsInput, isTrue);
    expect(engine.buildCommand(script), 'python main.py');
  });
}
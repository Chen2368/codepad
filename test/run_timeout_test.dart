import 'dart:async';

import 'package:codepad/data/models/program_language.dart';
import 'package:codepad/data/models/project.dart';
import 'package:codepad/data/models/run_result.dart';
import 'package:codepad/data/models/source_file.dart';
import 'package:codepad/features/editor/editor_controller.dart';
import 'package:codepad/runtime/runtime_engine.dart';
import 'package:codepad/runtime/runtime_factory.dart';
import 'package:flutter_test/flutter_test.dart';

Project buildPythonProject() {
  final DateTime now = DateTime.now();
  return Project(
    id: 'p-timeout',
    name: '等待输入',
    language: ProgramLanguage.python,
    files: const <SourceFile>[
      SourceFile(path: 'main.py', content: 'name = input()\nprint(name)\n'),
    ],
    createdAt: now,
    updatedAt: now,
  );
}

/// 一个「跑不完」的引擎：模拟程序卡在 `input()` 上等用户输入。
class _HangingEngine implements RuntimeEngine {
  _HangingEngine(this.language);

  @override
  final ProgramLanguage language;

  final Completer<RunResult> _done = Completer<RunResult>();
  final List<String> inputs = <String>[];
  bool cancelled = false;

  @override
  bool get isRunning => true;

  @override
  bool get supportsInput => true;

  @override
  String buildCommand(SourceFile file) => 'fake-run';

  @override
  Future<RunResult> run(
    SourceFile file, {
    void Function(String chunk)? onOutput,
    List<SourceFile> projectFiles = const <SourceFile>[],
    List<String> compilerFlags = const <String>[],
  }) {
    return _done.future;
  }

  @override
  Future<bool> writeInput(String text) async {
    inputs.add(text);
    return true;
  }

  @override
  Future<bool> closeInput() async => true;

  @override
  Future<void> cancel() async {
    cancelled = true;
    if (!_done.isCompleted) {
      _done.complete(const RunResult(status: RunStatus.cancelled));
    }
  }

  @override
  void dispose() {}
}

class _FixedFactory extends RuntimeFactory {
  _FixedFactory(this.engine);

  final RuntimeEngine engine;

  @override
  RuntimeEngine create(ProgramLanguage language) => engine;
}

void main() {
  testWidgets('一直不输入时，运行超时会自动停止', (WidgetTester tester) async {
    final _HangingEngine engine = _HangingEngine(ProgramLanguage.python);
    final EditorController controller = EditorController(
      project: buildPythonProject(),
      runtimeFactory: _FixedFactory(engine),
    );
    addTearDown(controller.dispose);
    controller.setRunTimeout(const Duration(seconds: 10));

    unawaited(controller.run());
    await tester.pump();
    expect(controller.status, RunStatus.running);

    await tester.pump(const Duration(seconds: 11));
    expect(engine.cancelled, isTrue);
    await tester.pump();
  });

  testWidgets('每送一次输入就重新计时，等用户的程序不会被误杀', (WidgetTester tester) async {
    final _HangingEngine engine = _HangingEngine(ProgramLanguage.python);
    final EditorController controller = EditorController(
      project: buildPythonProject(),
      runtimeFactory: _FixedFactory(engine),
    );
    addTearDown(controller.dispose);
    controller.setRunTimeout(const Duration(seconds: 10));

    unawaited(controller.run());
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(controller.status, RunStatus.running);

    // 用户慢慢打了一行发过来 —— 从这一刻起重新算 10 秒
    await controller.sendInput('张三');
    await tester.pump(const Duration(seconds: 6));
    expect(controller.status, RunStatus.running);
    expect(engine.cancelled, isFalse);
    expect(engine.inputs, <String>['张三\n']);

    // 距上次输入超过 10 秒：这才该判定为卡住
    await tester.pump(const Duration(seconds: 6));
    expect(engine.cancelled, isTrue);
    await tester.pump();
  });
}

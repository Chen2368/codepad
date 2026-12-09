import 'package:codepad/data/models/program_language.dart';
import 'package:codepad/data/models/project.dart';
import 'package:codepad/data/models/source_file.dart';
import 'package:codepad/features/editor/editor_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 行操作（复制 / 删除 / 上下移）的整条链路：控制器 → 文本控制器 → 工程内容。
void main() {
  EditorController build(String content) {
    final DateTime now = DateTime(2026, 1, 1);
    return EditorController(
      project: Project(
        id: 'p1',
        name: '测试工程',
        language: ProgramLanguage.python,
        files: <SourceFile>[
          SourceFile(path: 'main.py', content: content),
        ],
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  test('复制行会写回工程内容，并且能撤销', () {
    final EditorController controller = build('a = 1\nb = 2\n');
    controller.controllerFor(controller.activeFile).selection =
        const TextSelection.collapsed(offset: 0);

    controller.duplicateLine();

    expect(controller.activeFile.content, 'a = 1\na = 1\nb = 2\n');
    expect(controller.canUndo, isTrue);
    controller.undo();
    expect(controller.activeFile.content, 'a = 1\nb = 2\n');
  });

  test('上移 / 下移 / 删除行都走同一套写回', () {
    final EditorController controller = build('a = 1\nb = 2\nc = 3\n');
    controller.controllerFor(controller.activeFile).selection =
        const TextSelection.collapsed(offset: 6);

    controller.moveLineUp();
    expect(controller.activeFile.content, 'b = 2\na = 1\nc = 3\n');

    controller.moveLineDown();
    expect(controller.activeFile.content, 'a = 1\nb = 2\nc = 3\n');

    controller.deleteLine();
    expect(controller.activeFile.content, 'a = 1\nc = 3\n');
  });
}
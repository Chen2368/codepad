import 'package:codepad/data/models/program_language.dart';
import 'package:codepad/data/models/project.dart';
import 'package:codepad/data/models/source_file.dart';
import 'package:codepad/features/editor/editor_controller.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Ctrl+/ 的整条链路：控制器 → 文本控制器 → 工程内容（撤销栈 / 自动保存都靠它）。
void main() {
  EditorController build(ProgramLanguage language, String content) {
    final DateTime now = DateTime(2026, 1, 1);
    return EditorController(
      project: Project(
        id: 'p1',
        name: '测试工程',
        language: language,
        files: <SourceFile>[
          SourceFile(
            path: language == ProgramLanguage.python ? 'main.py' : 'main.c',
            content: content,
          ),
        ],
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  test('Python 文件用 # 注释选中行，工程内容同步更新', () {
    final EditorController controller =
        build(ProgramLanguage.python, 'x = 1\ny = 2\n');
    controller.controllerFor(controller.activeFile).selection =
        const TextSelection(baseOffset: 0, extentOffset: 11);

    controller.toggleCommentLines();

    expect(controller.activeFile.content, '# x = 1\n# y = 2\n');
    expect(controller.canUndo, isTrue);
  });

  test('C 文件用 // 注释，再按一次恢复', () {
    final EditorController controller =
        build(ProgramLanguage.c, 'int a;\nint b;\n');
    final TextEditingController text = controller.controllerFor(controller.activeFile);
    text.selection = const TextSelection(baseOffset: 0, extentOffset: 14);

    controller.toggleCommentLines();
    expect(controller.activeFile.content, '// int a;\n// int b;\n');

    controller.toggleCommentLines();
    expect(controller.activeFile.content, 'int a;\nint b;\n');
  });

  test('没有选区时只注释光标所在行', () {
    final EditorController controller =
        build(ProgramLanguage.c, 'int a;\nint b;\n');
    final TextEditingController text = controller.controllerFor(controller.activeFile);
    text.selection = const TextSelection.collapsed(offset: 8);

    controller.toggleCommentLines();

    expect(controller.activeFile.content, 'int a;\n// int b;\n');
  });

  test('撤销能退回注释前的样子', () {
    final EditorController controller =
        build(ProgramLanguage.python, 'a = 1\n');
    controller.controllerFor(controller.activeFile).selection =
        const TextSelection.collapsed(offset: 0);

    controller.toggleCommentLines();
    expect(controller.activeFile.content, '# a = 1\n');

    controller.undo();
    expect(controller.activeFile.content, 'a = 1\n');
  });
}

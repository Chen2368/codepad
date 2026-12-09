import 'package:codepad/core/text/indent_selection.dart';
import 'package:codepad/data/models/program_language.dart';
import 'package:codepad/features/editor/highlight/highlighting_controller.dart';
import 'package:codepad/features/editor/widgets/code_editor_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Tab / Shift+Tab 在真实输入框里的行为：需要真的按下键盘，验证
/// Shortcuts/Actions 接管生效，并且内容通过 onChanged 同步出去。
void main() {
  Future<TextEditingController> pumpEditor(
    WidgetTester tester,
    String text, {
    required List<String> sink,
  }) async {
    final HighlightingTextEditingController controller =
        HighlightingTextEditingController(
          text: text,
          language: ProgramLanguage.python,
        );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 400,
            child: CodeEditorView(
              controller: controller,
              fontSize: 14,
              showLineNumbers: false,
              showCompletions: false,
              onChanged: sink.add,
            ),
          ),
        ),
      ),
    );
    return controller;
  }

  testWidgets('选中多行按 Tab：整块缩进并同步到 onChanged', (WidgetTester tester) async {
    final List<String> changes = <String>[];
    final TextEditingController controller =
        await pumpEditor(tester, 'a\nb', sink: changes);

    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 3);
    await tester.pump();

    await tester.showKeyboard(find.byType(TextField));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();

    expect(controller.text, '    a\n    b');
    expect(changes, isNotEmpty);
    expect(changes.last, '    a\n    b');
  });

  testWidgets('Shift+Tab 把缩进退回去', (WidgetTester tester) async {
    final List<String> changes = <String>[];
    final TextEditingController controller =
        await pumpEditor(tester, '    a\n    b', sink: changes);

    controller.selection = const TextSelection(baseOffset: 0, extentOffset: 11);
    await tester.pump();

    await tester.showKeyboard(find.byType(TextField));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();

    expect(controller.text, 'a\nb');
    expect(changes.last, 'a\nb');
  });

  testWidgets('没有选区时按 Tab 只插一级缩进', (WidgetTester tester) async {
    final List<String> changes = <String>[];
    final TextEditingController controller =
        await pumpEditor(tester, 'abc', sink: changes);

    controller.selection = const TextSelection.collapsed(offset: 0);
    await tester.pump();

    await tester.showKeyboard(find.byType(TextField));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();

    expect(controller.text, '${kIndentUnit}abc');
    expect(controller.selection.baseOffset, kIndentUnit.length);
  });
}

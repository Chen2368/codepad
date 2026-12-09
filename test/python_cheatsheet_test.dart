import 'package:codepad/core/text/completion.dart';
import 'package:codepad/features/help/python_cheatsheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('速查表内容完整性', () {
    test('分组与条目都不为空', () {
      expect(pythonCheatSheet.length, greaterThanOrEqualTo(5));
      for (final CheatSection section in pythonCheatSheet) {
        expect(section.title.trim(), isNotEmpty);
        expect(section.entries, isNotEmpty);
      }
    });

    test('同一分组里名字不重复', () {
      for (final CheatSection section in pythonCheatSheet) {
        final List<String> names =
            section.entries.map((CheatEntry e) => e.name).toList();
        expect(names.toSet().length, names.length,
            reason: '「${section.title}」里有重名');
      }
    });

    test('示例代码不含全角标点（挑衅例除外）', () {
      const String forbidden = '（），：；。！？＂＇｛｝［］＝＋－＊／％＃＠｜＆';
      for (final CheatSection section in pythonCheatSheet) {
        for (final CheatEntry entry in section.entries) {
          final String? code = entry.code;
          if (code == null || entry.isBadExample) {
            continue;
          }
          for (int i = 0; i < code.length; i++) {
            expect(forbidden.contains(code[i]), isFalse,
                reason: '「${section.title} / ${entry.name}」的示例含全角「${code[i]}」');
          }
        }
      }
    });

    test('报错分组覆盖常见异常类型', () {
      final CheatSection section = pythonCheatSheet
          .firstWhere((CheatSection s) => s.title == '报错怎么办');
      final String names =
          section.entries.map((CheatEntry e) => e.name).join(' ');
      for (final String type in <String>[
        'SyntaxError',
        'IndentationError',
        'NameError',
        'TypeError',
        'ValueError',
        'ZeroDivisionError',
        'IndexError',
        'KeyError',
        'AttributeError',
        'ModuleNotFoundError',
        'RecursionError',
        'FileNotFoundError',
      ]) {
        expect(names, contains(type));
      }
    });

    test('内置函数分组的条目与补全词表不脱节', () {
      // pythonCompletions 里 detail == '内置' 的 label，都该在速查表里有条目
      final List<String> builtins = pythonCompletions
          .where((CompletionItem item) => item.detail == '内置')
          .map((CompletionItem item) => item.label)
          .toList();
      expect(builtins, isNotEmpty);

      final CheatSection section = pythonCheatSheet
          .firstWhere((CheatSection s) => s.title == '内置函数');
      final String names =
          section.entries.map((CheatEntry e) => e.name).join(' ');

      for (final String builtin in builtins) {
        expect(names, contains(builtin),
            reason: '内置函数「$builtin」在补全里有，速查表里却没有');
      }
    });
  });

  group('速查页渲染', () {
    testWidgets('能滚到每一组，且示例整段可复制', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: PythonCheatsheetPage()),
      );
      await tester.pumpAndSettle();

      expect(find.text('Python 速查'), findsOneWidget);
      expect(find.text('平板上的三个坑'), findsOneWidget);

      // 后面的分组要滚下去才会被 ListView 建出来
      for (final String title in <String>[
        '语法要点',
        '内置函数',
        '常用标准库',
        '报错怎么办',
      ]) {
        final Finder finder = find.text(title);
        for (int i = 0; i < 40 && finder.evaluate().isEmpty; i++) {
          await tester.drag(
            find.byType(ListView),
            const Offset(0, -400),
          );
          await tester.pump();
        }
        expect(finder, findsOneWidget, reason: '滚不到「$title」');
      }

      // 示例代码用 SelectableText（可整段选中复制）
      expect(find.byType(SelectableText), findsWidgets);
    });
  });
}
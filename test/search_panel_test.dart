import 'package:codepad/core/text/project_search.dart';
import 'package:codepad/features/editor/widgets/search_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('没有查询时显示提示，不占结果位', (WidgetTester tester) async {
    await tester.pumpWidget(
      _wrap(
        SearchPanel(
          matches: const <ProjectMatch>[],
          onQueryChanged: (String _) {},
          onTapMatch: (ProjectMatch _) {},
          onClose: () {},
        ),
      ),
    );
    expect(find.text('输入关键字，工程里所有文件都会搜'), findsOneWidget);
  });

  testWidgets('有命中时列出预览与「文件:行号」', (WidgetTester tester) async {
    await tester.pumpWidget(
      _wrap(
        SearchPanel(
          matches: const <ProjectMatch>[
            ProjectMatch(
              path: 'util.c',
              line: 3,
              column: 5,
              start: 12,
              length: 3,
              preview: 'int add(int a, int b)',
            ),
          ],
          onQueryChanged: (String _) {},
          onTapMatch: (ProjectMatch _) {},
          onClose: () {},
        ),
      ),
    );
    expect(find.text('int add(int a, int b)'), findsOneWidget);
    expect(find.text('util.c:3'), findsOneWidget);
    expect(find.text('1 处'), findsOneWidget);
  });

  testWidgets('点一条会回调该命中', (WidgetTester tester) async {
    ProjectMatch? tapped;
    await tester.pumpWidget(
      _wrap(
        SearchPanel(
          matches: const <ProjectMatch>[
            ProjectMatch(
              path: 'main.c',
              line: 7,
              column: 1,
              start: 40,
              length: 4,
              preview: 'main',
            ),
          ],
          onQueryChanged: (String _) {},
          onTapMatch: (ProjectMatch match) => tapped = match,
          onClose: () {},
        ),
      ),
    );
    await tester.tap(find.text('main'));
    await tester.pump();
    expect(tapped, isNotNull);
    expect(tapped!.line, 7);
  });
}
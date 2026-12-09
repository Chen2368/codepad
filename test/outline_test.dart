import 'package:codepad/data/models/program_language.dart';
import 'package:codepad/features/editor/outline.dart';
import 'package:flutter_test/flutter_test.dart';

const String _pythonSample = '''
"""
模块说明
def fake(): 不该出现
"""
import math

def main():
    print('hi')

class Greeter:
    """问候"""
    def __init__(self, name):
        self.name = name

    async def hello(self):
        print(self.name)

# def commented(): pass
def after():
    pass
''';

const String _cSample = '''
#include <stdio.h>

// int notreal(void) { }
/* void alsofake(void) {
} */

struct Point {
    int x;
    int y;
};

static int add(int a, int b) {
    return a + b;
}

int main(void) {
    if (add(1, 2) > 0) {
        printf("hi\\n");
    }
    return 0;
}
''';

void main() {
  group('Python 大纲', () {
    final List<OutlineEntry> entries =
        extractOutline(_pythonSample, ProgramLanguage.python);

    test('认出顶层函数、类和方法，行号对得上', () {
      expect(
        entries.map((OutlineEntry e) => '${e.label}@${e.line}').toList(),
        <String>[
          'main@7',
          'Greeter@10',
          '__init__@12',
          'hello@15',
          'after@19',
        ],
      );
    });

    test('类里的方法标成 method 并缩进一层', () {
      final OutlineEntry cls = entries.firstWhere(
        (OutlineEntry e) => e.label == 'Greeter',
      );
      expect(cls.kind, OutlineKind.type);
      expect(cls.depth, 0);

      final OutlineEntry method = entries.firstWhere(
        (OutlineEntry e) => e.label == 'hello',
      );
      expect(method.kind, OutlineKind.method);
      expect(method.depth, 1);
      expect(method.detail, '(self)');
    });

    test('三引号里的假 def 和注释里的不出现', () {
      expect(
        entries.any((OutlineEntry e) => e.label == 'fake'),
        isFalse,
        reason: '三引号字符串里的内容不是代码',
      );
      expect(
        entries.any((OutlineEntry e) => e.label == 'commented'),
        isFalse,
        reason: '# 注释掉的函数不该出现在大纲里',
      );
    });

    test('制表符缩进也能算对层级', () {
      const String tabbed = 'class A:\n\tdef m(self):\n\t\tpass\n';
      final List<OutlineEntry> list =
          extractOutline(tabbed, ProgramLanguage.python);
      expect(list.map((OutlineEntry e) => e.label).toList(), <String>['A', 'm']);
      expect(list.last.depth, 1);
    });
  });

  group('C 大纲', () {
    final List<OutlineEntry> entries = extractOutline(_cSample, ProgramLanguage.c);

    test('认出 struct 和函数，行号对得上', () {
      expect(
        entries.map((OutlineEntry e) => '${e.label}@${e.line}').toList(),
        <String>['Point@7', 'add@12', 'main@16'],
      );
    });

    test('if / for 这类控制语句不算函数', () {
      expect(
        entries.map((OutlineEntry e) => e.label).toList(),
        isNot(contains('if')),
      );
      expect(
        entries.map((OutlineEntry e) => e.label).toList(),
        isNot(contains('printf')),
      );
    });

    test('注释里的函数不出现', () {
      expect(entries.any((OutlineEntry e) => e.label == 'notreal'), isFalse);
      expect(entries.any((OutlineEntry e) => e.label == 'alsofake'), isFalse);
    });

    test('C++ 也走同一套识别', () {
      const String cpp = 'int value() {\n  return 1;\n}\n';
      final List<OutlineEntry> list = extractOutline(cpp, ProgramLanguage.cpp);
      expect(list.single.label, 'value');
    });
  });

  test('空文件和未知语言返回空列表', () {
    expect(extractOutline('', ProgramLanguage.python), isEmpty);
    expect(extractOutline('int main(void) { return 0; }', null), isEmpty);
  });
}

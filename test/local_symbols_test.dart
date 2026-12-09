import 'package:codepad/core/text/local_symbols.dart';
import 'package:codepad/data/models/program_language.dart';
import 'package:codepad/data/models/source_file.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Python：函数 / 类 / 变量 / 循环变量都抽出来', () {
    final items = localCompletions(
      'def average(ls):\n'
      '    return sum(ls)\n'
      'class Greeter:\n'
      '    pass\n'
      'limit = 3\n'
      'for item in ls:\n'
      '    print(item)\n',
      ProgramLanguage.python,
    );
    final labels = items.map((e) => e.label).toSet();
    expect(labels.contains('average'), isTrue);
    expect(labels.contains('Greeter'), isTrue);
    expect(labels.contains('limit'), isTrue);
    expect(labels.contains('item'), isTrue);
    final fn = items.firstWhere((e) => e.label == 'average');
    expect(fn.insert, 'average()');
    expect(fn.detail, '本文件函数');
  });

  test('Python：注释与三引号里的假函数不出现', () {
    final items = localCompletions(
      '# def fake():\n'
      'text = """\n'
      'def inside():\n'
      '"""\n'
      'def real():\n'
      '    pass\n',
      ProgramLanguage.python,
    );
    final labels = items.map((e) => e.label).toSet();
    expect(labels.contains('real'), isTrue);
    expect(labels.contains('fake'), isFalse);
    expect(labels.contains('inside'), isFalse);
  });

  test('Python：同名只留一次', () {
    final items = localCompletions(
      'x = 1\ny = x\nx = 2\n',
      ProgramLanguage.python,
    );
    expect(items.where((e) => e.label == 'x').length, 1);
  });

  test('C：函数 / 结构体 / 宏 / 全局变量', () {
    final items = localCompletions(
      '#define MAX 10\n'
      'struct Point { int x; int y; };\n'
      'static int add(int a, int b) {\n'
      '    return a + b;\n'
      '}\n'
      'int counter = 0;\n',
      ProgramLanguage.c,
    );
    final labels = items.map((e) => e.label).toSet();
    expect(labels.contains('MAX'), isTrue);
    expect(labels.contains('Point'), isTrue);
    expect(labels.contains('add'), isTrue);
    expect(labels.contains('counter'), isTrue);
    final fn = items.firstWhere((e) => e.label == 'add');
    expect(fn.insert, 'add()');
  });

  test('C：控制语句不当函数', () {
    final items = localCompletions(
      'int main(void) {\n'
      '    if (x) {\n'
      '        return 1;\n'
      '    }\n'
      '}\n',
      ProgramLanguage.c,
    );
    final labels = items.map((e) => e.label).toSet();
    expect(labels.contains('if'), isFalse);
    expect(labels.contains('main'), isTrue);
  });

  test('C：注释里的假函数不出现', () {
    final items = localCompletions(
      '// int fake(void) {\n'
      '/* static int hidden(void) { */\n'
      'int real(void) {\n'
      '    return 0;\n'
      '}\n',
      ProgramLanguage.c,
    );
    final labels = items.map((e) => e.label).toSet();
    expect(labels.contains('fake'), isFalse);
    expect(labels.contains('hidden'), isFalse);
    expect(labels.contains('real'), isTrue);
  });

  test('未知语言返回空', () {
    expect(localCompletions('def f(): pass\n', null), isEmpty);
  });

  test('跨文件：别的文件里的函数也进补全条，标「工程」', () {
    final files = <SourceFile>[
      const SourceFile(path: 'util.py', content: 'def average(ls):\n    pass\n'),
      const SourceFile(path: 'main.py', content: 'def main():\n    pass\n'),
    ];
    final items = projectLocalCompletions(files, ProgramLanguage.python);
    final labels = items.map((e) => e.label).toSet();
    expect(labels.contains('average'), isTrue);
    expect(labels.contains('main'), isTrue);
    final avg = items.firstWhere((e) => e.label == 'average');
    expect(avg.detail, '工程');
    expect(avg.insert, 'average()');
  });

  test('跨文件：同名只留一次', () {
    final files = <SourceFile>[
      const SourceFile(path: 'a.py', content: 'def dup():\n    pass\n'),
      const SourceFile(path: 'b.py', content: 'def dup():\n    pass\n'),
    ];
    expect(
      projectLocalCompletions(files, ProgramLanguage.python)
          .where((e) => e.label == 'dup')
          .length,
      1,
    );
  });
}
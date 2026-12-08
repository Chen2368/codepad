import 'package:codepad/core/text/completion.dart';
import 'package:codepad/runtime/compile_diagnostic.dart';
import 'package:codepad/runtime/python_diagnostic.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Python traceback 解析', () {
    List<String> traceback(List<String> body) => body;

    CompileDiagnostic? feed(PythonDiagnosticParser parser, List<String> lines) {
      CompileDiagnostic? found;
      for (final String line in lines) {
        found = parser.parseLine(line) ?? found;
      }
      return found;
    }

    test('File/line + 异常行 → 可跳行的诊断与中文提示', () {
      final CompileDiagnostic? d = feed(PythonDiagnosticParser(), traceback(<String>[
        'Traceback (most recent call last):',
        '  File "/data/run/py/main/main.py", line 7, in <module>',
        '    print(1 / 0)',
        'ZeroDivisionError: division by zero',
      ]));
      expect(d, isNotNull);
      expect(d!.line, 7);
      expect(d.file, endsWith('main.py'));
      expect(d.message, contains('ZeroDivisionError'));
      expect(d.hint, contains('除以 0'));
      expect(d.severity, DiagnosticSeverity.error);
    });

    test('语法错误（无 traceback 帧时的普通输出不误判）', () {
      final PythonDiagnosticParser parser = PythonDiagnosticParser();
      expect(parser.parseLine('这是普通输出 Error'), isNull); // 不是 fooError 形式
      expect(parser.parseLine('ValueError'), isNull); // 没有位置信息
    });

    test('嵌套调用取最后一帧（最深的那层）', () {
      final CompileDiagnostic? d = feed(PythonDiagnosticParser(), traceback(<String>[
        'Traceback (most recent call last):',
        '  File "main.py", line 3, in <module>',
        '    f()',
        '  File "main.py", line 8, in f',
        '    return 1 / 0',
        'ZeroDivisionError: division by zero',
      ]));
      expect(d!.line, 8);
      expect(d.message, isNotEmpty);
    });

    test('NameError 给出「未定义的名字」提示', () {
      final CompileDiagnostic? d = feed(PythonDiagnosticParser(), traceback(<String>[
        'Traceback (most recent call last):',
        '  File "a.py", line 2, in <module>',
        '    print(x)',
        "NameError: name 'x' is not defined",
      ]));
      expect(d!.hint, contains('未定义'));
    });

    test('IndentationError 提示缩进', () {
      final CompileDiagnostic? d = feed(PythonDiagnosticParser(), traceback(<String>[
        '  File "a.py", line 4',
        '    print(1)',
        'IndentationError: unexpected indent',
      ]));
      expect(d!.line, 4);
      expect(d.hint, contains('缩进'));
    });

    test('ModuleNotFoundError 提示「未内置第三方库」', () {
      final CompileDiagnostic? d = feed(PythonDiagnosticParser(), traceback(<String>[
        '  File "a.py", line 1, in <module>',
        "ModuleNotFoundError: No module named 'numpy'",
      ]));
      expect(d!.hint, contains('标准库'));
    });

    test('同一个解析器可连续处理多次报错', () {
      final PythonDiagnosticParser parser = PythonDiagnosticParser();
      final CompileDiagnostic? first = feed(parser, <String>[
        '  File "a.py", line 5, in <module>',
        'TypeError: bad',
      ]);
      final CompileDiagnostic? second = feed(parser, <String>[
        '  File "a.py", line 9, in <module>',
        'KeyError: 1',
      ]);
      expect(first!.line, 5);
      expect(second!.line, 9);
    });
  });

  group('Python 补全', () {
    test('Python 文件给的是 Python 词表（不是 C 的）', () {
      final List<CompletionItem> py =
          suggestCompletions('pri', 3, catalog: catalogFor('python'));
      expect(py.first.label, 'print');

      final List<CompletionItem> c =
          suggestCompletions('pri', 3, catalog: catalogFor('c'));
      expect(c.first.label, 'printf');
    });

    test('python 片段可被命中（def / main / for）', () {
      expect(
        suggestCompletions('de', 2, catalog: catalogFor('python'))
            .map((CompletionItem i) => i.label),
        contains('def'),
      );
      expect(
        suggestCompletions('mai', 3, catalog: catalogFor('python')).first.label,
        'main',
      );
      expect(
        suggestCompletions('fo', 2, catalog: catalogFor('python')).first.label,
        'for',
      );
    });
  });
}
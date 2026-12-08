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
    test('reset() 清掉上一次运行残留的帧', () {
      final PythonDiagnosticParser parser = PythonDiagnosticParser();

      // 上一次运行：有一帧但没有异常行（比如用户 Ctrl+C 或者输出被截断）
      expect(parser.parseLine('  File "/w/main.py", line 9, in f'), isNull);

      // 不 reset 的话，下面的异常行会错误地跳到第 9 行
      parser.reset();
      expect(parser.parseLine('ValueError: bad value'), isNull);

      // reset 之后正常的 traceback 仍然能解析
      parser.parseLine('  File "/w/main.py", line 3, in g');
      final CompileDiagnostic? d = parser.parseLine('ValueError: bad value');
      expect(d, isNotNull);
      expect(d!.line, 3);
      expect(d.message, contains('bad value'));
    });

    test('同一个解析器连续两次异常都取各自最后一帧', () {
      final PythonDiagnosticParser parser = PythonDiagnosticParser();
      parser.parseLine('  File "/w/a.py", line 2, in outer');
      parser.parseLine('  File "/w/a.py", line 7, in inner');
      expect(parser.parseLine('KeyError: \'k\'')!.line, 7);
      parser.parseLine('  File "/w/a.py", line 11, in h');
      expect(parser.parseLine('TypeError: nope')!.line, 11);
    });  });

    group('提示细化到具体消息', () {
      String hintOf(String typeLine) {
        final PythonDiagnosticParser parser = PythonDiagnosticParser();
        parser.parseLine('  File "/w/main.py", line 4, in <module>');
        final CompileDiagnostic? d = parser.parseLine(typeLine);
        expect(d, isNotNull, reason: typeLine);
        return d!.hint!;
      }

      test('少了冒号', () {
        expect(hintOf("SyntaxError: expected ':'"), contains('冒号'));
      });

      test('括号/引号没闭合', () {
        expect(hintOf("SyntaxError: '(' was never closed"), contains('配对'));
      });

      test('中文标点', () {
        expect(
          hintOf("SyntaxError: invalid character '，' (U+FF0C)"),
          contains('中文标点'),
        );
      });

      test('字符串引号没闭合', () {
        expect(
          hintOf('SyntaxError: unterminated string literal (detected at line 4)'),
          contains('引号没有闭合'),
        );
      });

      test('冒号下一行没缩进', () {
        expect(
          hintOf('IndentationError: expected an indented block after '
              "'if' statement on line 3"),
          contains('必须缩进'),
        );
      });

      test('str 和 int 相加', () {
        expect(
          hintOf('TypeError: can only concatenate str (not "int") to str'),
          contains('str(n)'),
        );
      });

      test('名字未定义时带上具体名字', () {
        expect(hintOf("NameError: name 'totl' is not defined"), contains('totl'));
      });

      test('字典键不存在时带上具体键', () {
        expect(hintOf("KeyError: 'age'"), contains('age'));
      });

      test('模块不存在时带上模块名，并说明只内置标准库', () {
        final String hint = hintOf("ModuleNotFoundError: No module named 'numpy'");
        expect(hint, contains('numpy'));
        expect(hint, contains('标准库'));
      });

      test('没有更具体建议时退回按类型的通用提示', () {
        expect(hintOf('ZeroDivisionError: division by zero'), contains('除以 0'));
      });
    });

  group('多帧 traceback：每层都能跳', () {
    test('两层调用给出两条诊断，最里面才是错误', () {
      final PythonDiagnosticParser p = PythonDiagnosticParser();
      expect(p.parseLineAll('Traceback (most recent call last):'), isEmpty);
      expect(p.parseLineAll('  File "/w/main.py", line 12, in <module>'), isEmpty);
      expect(p.parseLineAll('    boom()'), isEmpty);
      expect(p.parseLineAll('  File "/w/main.py", line 3, in boom'), isEmpty);
      final List<CompileDiagnostic> out =
          p.parseLineAll('ZeroDivisionError: division by zero');
      expect(out.length, 2);
      expect(out.first.severity, DiagnosticSeverity.note);
      expect(out.first.line, 12);
      expect(out.first.message, contains('main.py:12'));
      expect(out.last.severity, DiagnosticSeverity.error);
      expect(out.last.line, 3);
      expect(out.last.hint, contains('除以 0'));
    });

    test('parseLine 仍只返回最里面一帧', () {
      final PythonDiagnosticParser p = PythonDiagnosticParser();
      p.parseLineAll('Traceback (most recent call last):');
      p.parseLineAll('  File "/w/main.py", line 12, in <module>');
      p.parseLineAll('  File "/w/main.py", line 3, in boom');
      final CompileDiagnostic? d =
          p.parseLine('TypeError: unsupported operand type(s)');
      expect(d!.line, 3);
    });

    test('标准库帧被过滤，只剩用户代码', () {
      final PythonDiagnosticParser p = PythonDiagnosticParser();
      p.parseLineAll('Traceback (most recent call last):');
      p.parseLineAll('  File "/w/main.py", line 5, in <module>');
      p.parseLineAll(
          '  File "/d/chaquopy/lib/python3.10/random.py", line 200, in randint');
      final List<CompileDiagnostic> out =
          p.parseLineAll('ValueError: empty range for randrange()');
      expect(out.length, 1);
      expect(out.single.line, 5);
      expect(out.single.severity, DiagnosticSeverity.error);
    });

    test('整条栈都在标准库时不出诊断', () {
      final PythonDiagnosticParser p = PythonDiagnosticParser();
      p.parseLineAll('Traceback (most recent call last):');
      p.parseLineAll(
          '  File "/x/chaquopy/lib/python3.10/json/__init__.py", line 1, in loads');
      expect(p.parseLineAll('ValueError: bad'), isEmpty);
    });

    test('新的 traceback 不会继承上一条的帧', () {
      final PythonDiagnosticParser p = PythonDiagnosticParser();
      p.parseLineAll('Traceback (most recent call last):');
      p.parseLineAll('  File "/w/a.py", line 1, in <module>');
      p.parseLine('NameError: name \'x\' is not defined');
      p.parseLineAll('Traceback (most recent call last):');
      p.parseLineAll('  File "/w/b.py", line 9, in <module>');
      final List<CompileDiagnostic> out = p.parseLineAll('KeyError: \'k\'');
      expect(out.length, 1);
      expect(out.single.line, 9);
      expect(out.single.file, endsWith('b.py'));
    });
  });
}

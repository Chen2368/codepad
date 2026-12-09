import 'package:codepad/runtime/compile_diagnostic.dart';
import 'package:codepad/runtime/python_lint.dart';
import 'package:flutter_test/flutter_test.dart';

List<CompileDiagnostic> lint(String source, {int limit = 3}) =>
    PythonPunctLint.check(source, file: 'main.py', limit: limit);

void main() {
  group('Python 全角标点体检', () {
    test('半角代码一个字都不报', () {
      const String source = 'def f(x):\n'
          '    return x * 2\n'
          '\n'
          'print(f(3), [1, 2], {"a": 1})\n';
      expect(lint(source), isEmpty);
    });

    test('全角括号报错，行号正确', () {
      final List<CompileDiagnostic> found = lint('print（"hi"）\n');

      expect(found, isNotEmpty);
      expect(found.first.line, 1);
      expect(found.first.message, contains('（'));
      expect(found.first.hint, contains('半角'));
      expect(found.first.severity, DiagnosticSeverity.error);
    });

    test('中文注释里的标点不算', () {
      const String source = '# 先算平均值（四舍五入），再打印结果。\n'
          'print(1)\n';
      expect(lint(source), isEmpty);
    });

    test('字符串里的中文标点不算', () {
      const String source = 'print("你好，世界！（真的）")\n'
          "print('合计：3 项；完成。')\n";
      expect(lint(source), isEmpty);
    });

    test('三引号字符串整段都不算', () {
      const String source = 'doc = """\n'
          '说明：这里全是（中文）标点，, 。\n'
          '"""\n'
          'print(doc)\n';
      expect(lint(source), isEmpty);
    });

    test('三引号结束后面的全角标点还能抓到', () {
      const String source = 'doc = """ok"""\n'
          'print（doc）\n';
      final List<CompileDiagnostic> found = lint(source);

      expect(found, hasLength(2)); // （ 和 ） 各一条
      expect(found.first.line, 2);
    });

    test('转义的引号不会把字符串状态搞乱', () {
      const String source = 'a = "他说\\"你好（世界）\\""\n'
          'print（a）\n';
      final List<CompileDiagnostic> found = lint(source);

      expect(found, hasLength(2));
      expect(found.first.line, 2);
    });

    test('表意空格（U+3000）会提示换成普通空格', () {
      final List<CompileDiagnostic> found = lint('x = 1\u3000+ 2\n');

      expect(found, hasLength(1));
      expect(found.first.message, contains('　'));
    });

    test('limit 生效，最多报 limit 条', () {
      final List<CompileDiagnostic> found =
          lint('print（"a"，"b"，"c"，"d"）\n', limit: 2);

      expect(found, hasLength(2));
    });

    test('未闭合的单引号不会让后面整片误报', () {
      final List<CompileDiagnostic> found = lint("s = 'abc\nprint（1）\n");

      expect(found, hasLength(2));
      expect(found.first.line, 2);
    });
  });
}

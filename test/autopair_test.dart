import 'package:codepad/core/text/autopair.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TextEditingValue _v(String text, int caret) {
  return TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: caret),
  );
}

/// 模拟「在 old 的光标处输入 ch」，走 formatter。
TextEditingValue _type(AutoPairFormatter f, String old, int caret, String ch) {
  final TextEditingValue oldValue = _v(old, caret);
  final TextEditingValue newValue = TextEditingValue(
    text: '${old.substring(0, caret)}$ch${old.substring(caret)}',
    selection: TextSelection.collapsed(offset: caret + ch.length),
  );
  return f.formatEditUpdate(oldValue, newValue);
}

void main() {
  final AutoPairFormatter formatter = AutoPairFormatter();

  test('打左括号自动补右括号，光标停在中间', () {
    final TextEditingValue r = _type(formatter, '', 0, '(');
    expect(r.text, '()');
    expect(r.selection.baseOffset, 1);
  });

  test('打左花括号、方括号同样补全', () {
    expect(_type(formatter, 'int a;', 6, '{').text, 'int a;{}');
    expect(_type(formatter, 'a', 1, '[').text, 'a[]');
  });

  test('光标后面已经是右括号时，打右括号只是跳过去', () {
    final TextEditingValue r = _type(formatter, 'f()', 2, ')');
    expect(r.text, 'f()');
    expect(r.selection.baseOffset, 3);
  });

  test('光标后面不是右括号时，右括号照常插入', () {
    final TextEditingValue r = _type(formatter, 'a', 1, ')');
    expect(r.text, 'a)');
    expect(r.selection.baseOffset, 2);
  });

  test('引号自动配全', () {
    final TextEditingValue r = _type(formatter, '', 0, '"');
    expect(r.text, '""');
    expect(r.selection.baseOffset, 1);
  });

  test('词中间的引号不配全（it\'s 不会变成 it\'\'s）', () {
    final TextEditingValue r = _type(formatter, 'its', 3, "'");
    expect(r.text, "its'");
  });

  test('光标后面是右括号时，左括号不再多补一层', () {
    final TextEditingValue r = _type(formatter, 'f()', 2, '(');
    expect(r.text, 'f(()');
  });

  test('有输入法组合文本时不管', () {
    final TextEditingValue oldValue = _v('', 0);
    const TextEditingValue newValue = TextEditingValue(
      text: '(',
      selection: TextSelection.collapsed(offset: 1),
      composing: TextRange(start: 0, end: 1),
    );
    expect(formatter.formatEditUpdate(oldValue, newValue).text, '(');
  });

  test('粘贴多字符不动', () {
    final TextEditingValue oldValue = _v('', 0);
    final TextEditingValue newValue = _v('print(1)', 8);
    expect(formatter.formatEditUpdate(oldValue, newValue).text, 'print(1)');
  });

  test('有选区时不动（保持原样）', () {
    const TextEditingValue oldValue = TextEditingValue(
      text: 'abc',
      selection: TextSelection(baseOffset: 0, extentOffset: 3),
    );
    final TextEditingValue newValue = _v('(', 1);
    expect(formatter.formatEditUpdate(oldValue, newValue).text, '(');
  });
}
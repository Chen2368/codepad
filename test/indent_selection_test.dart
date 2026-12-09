import 'package:codepad/core/text/indent_selection.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TextEditingValue _v(String text, int base, [int? extent]) {
  return TextEditingValue(
    text: text,
    selection: TextSelection(baseOffset: base, extentOffset: extent ?? base),
  );
}

void main() {
  group('indentSelection', () {
    test('光标在行中：插入 4 个空格，光标跟着走', () {
      final TextEditingValue result = indentSelection(_v('abc', 2));
      expect(result.text, 'ab    c');
      expect(result.selection.baseOffset, 6);
      expect(result.selection.isCollapsed, isTrue);
    });

    test('选了多行：每一行都加缩进，选区仍是那几行', () {
      final TextEditingValue result = indentSelection(_v('a\nb\nc', 0, 3));
      expect(result.text, '    a\n    b\nc');
      expect(result.selection.baseOffset, 0);
      expect(result.selection.extentOffset, 11);
    });

    test('空行不会被打上缩进（不留尾随空格）', () {
      final TextEditingValue result = indentSelection(_v('a\n\nb\n', 0, 5));
      expect(result.text, '    a\n\n    b\n');
    });

    test('选区从行中间开始也按整行处理', () {
      final TextEditingValue result = indentSelection(_v('aa\nbb', 1, 4));
      expect(result.text, '    aa\n    bb');
    });

    test('非法选区原样返回', () {
      const TextEditingValue bad = TextEditingValue(
        text: 'x',
        selection: TextSelection.collapsed(offset: -1),
      );
      expect(indentSelection(bad).text, 'x');
    });
  });

  group('outdentSelection', () {
    test('光标在缩进行里：删掉行首 4 个空格', () {
      final TextEditingValue result = outdentSelection(_v('    abc', 7));
      expect(result.text, 'abc');
      expect(result.selection.baseOffset, 3);
    });

    test('缩进不足 4 空格时只删现有的', () {
      final TextEditingValue result = outdentSelection(_v('  abc', 3));
      expect(result.text, 'abc');
      expect(result.selection.baseOffset, 1);
    });

    test('行首是 Tab 时删掉那个 Tab', () {
      final TextEditingValue result = outdentSelection(_v('\tabc', 2));
      expect(result.text, 'abc');
      expect(result.selection.baseOffset, 1);
    });

    test('选了多行：每行去掉一级缩进', () {
      final TextEditingValue result =
          outdentSelection(_v('    a\n    b\nc', 0, 13));
      expect(result.text, 'a\nb\nc');
      expect(result.selection.baseOffset, 0);
      expect(result.selection.extentOffset, 5);
    });

    test('本来没缩进的行不动', () {
      final TextEditingValue result = outdentSelection(_v('a\n  b', 0, 2));
      expect(result.text, 'a\nb');
    });

    test('没有可删的缩进时原样返回', () {
      final TextEditingValue value = _v('abc', 1);
      expect(outdentSelection(value).text, 'abc');
      expect(outdentSelection(value).selection.baseOffset, 1);
    });
  });

  group('行首行尾辅助函数', () {
    test('lineStartAt / lineEndAt', () {
      const String text = 'aa\nbb\ncc';
      expect(lineStartAt(text, 0), 0);
      expect(lineStartAt(text, 1), 0);
      expect(lineStartAt(text, 3), 3);
      expect(lineEndAt(text, 0), 2);
      expect(lineEndAt(text, 3), 5);
      expect(lineEndAt(text, 8), 8);
    });
  });
}

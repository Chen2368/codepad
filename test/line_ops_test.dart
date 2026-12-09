import 'package:codepad/core/text/line_ops.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TextEditingValue _v(String text, int base, [int? extent]) {
  return TextEditingValue(
    text: text,
    selection: TextSelection(baseOffset: base, extentOffset: extent ?? base),
  );
}

void main() {
  group('duplicateLines', () {
    test('光标所在行复制一份，光标跟到副本', () {
      final TextEditingValue r = duplicateLines(_v('a\nb\nc', 2));
      expect(r.text, 'a\nb\nb\nc');
      expect(r.selection.isCollapsed, isTrue);
      expect(r.selection.baseOffset, 4);
    });

    test('最后一行（无尾换行）也能复制', () {
      final TextEditingValue r = duplicateLines(_v('a\nb', 3));
      expect(r.text, 'a\nb\nb');
    });

    test('选中两行就复制两行', () {
      final TextEditingValue r = duplicateLines(_v('a\nb\nc', 0, 3));
      expect(r.text, 'a\nb\na\nb\nc');
    });

    test('空文件不动', () {
      expect(duplicateLines(_v('', 0)).text, '');
    });
  });

  group('deleteLines', () {
    test('删掉中间一行，光标落在原处', () {
      final TextEditingValue r = deleteLines(_v('a\nb\nc', 2));
      expect(r.text, 'a\nc');
      expect(r.selection.baseOffset, 2);
    });

    test('删最后一行（含前一行的换行）', () {
      expect(deleteLines(_v('a\nb\n', 3)).text, 'a\n');
    });

    test('选中两行一次删掉', () {
      expect(deleteLines(_v('a\nb\nc', 0, 3)).text, 'c');
    });

    test('只剩一行就删成空文件', () {
      final TextEditingValue r = deleteLines(_v('abc', 1));
      expect(r.text, '');
      expect(r.selection.baseOffset, 0);
    });
  });

  group('moveLinesUp', () {
    test('中间行上移，选区跟着走', () {
      final TextEditingValue r = moveLinesUp(_v('a\nb\nc', 2));
      expect(r.text, 'b\na\nc');
      expect(r.selection.baseOffset, 0);
    });

    test('已经在第一行就不动', () {
      expect(moveLinesUp(_v('a\nb', 0)).text, 'a\nb');
    });

    test('多行块整体上移', () {
      final TextEditingValue r = moveLinesUp(_v('a\nb\nc\nd', 2, 5));
      expect(r.text, 'b\nc\na\nd');
      expect(r.selection.baseOffset, 0);
      expect(r.selection.extentOffset, 3);
    });
  });

  group('moveLinesDown', () {
    test('中间行下移', () {
      final TextEditingValue r = moveLinesDown(_v('a\nb\nc', 0));
      expect(r.text, 'b\na\nc');
      expect(r.selection.baseOffset, 2);
    });

    test('最后一行不动', () {
      expect(moveLinesDown(_v('a\nb', 2)).text, 'a\nb');
    });

    test('多行块整体下移', () {
      final TextEditingValue r = moveLinesDown(_v('a\nb\nc\nd', 0, 3));
      expect(r.text, 'c\na\nb\nd');
      expect(r.selection.baseOffset, 2);
      expect(r.selection.extentOffset, 5);
    });
  });

  group('lineBlockOf', () {
    test('选区停在下一行行首时不含那一行', () {
      final ({int start, int end}) block = lineBlockOf('a\nb\nc', const TextSelection(baseOffset: 0, extentOffset: 2));
      expect(block.start, 0);
      expect(block.end, 1);
    });
  });
}

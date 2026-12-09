import 'package:codepad/core/text/toggle_comment.dart';
import 'package:codepad/data/models/program_language.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

TextEditingValue _v(String text, int base, [int? extent]) {
  return TextEditingValue(
    text: text,
    selection: TextSelection(baseOffset: base, extentOffset: extent ?? base),
  );
}

void main() {
  test('前缀：Python 是 #，C / C++ 是 //', () {
    expect(commentPrefixFor(ProgramLanguage.python), '#');
    expect(commentPrefixFor(ProgramLanguage.c), '//');
    expect(commentPrefixFor(ProgramLanguage.cpp), '//');
    expect(commentPrefixFor(null), '//');
  });

  test('选中多行加注释，缩进保留', () {
    final TextEditingValue r =
        toggleComment(_v('if x:\n    y()\nz()', 0, 15), prefix: '#');
    expect(r.text, '# if x:\n    # y()\n# z()');
    expect(r.selection.baseOffset, 0);
    expect(r.selection.extentOffset, r.text.length);
  });

  test('全都注释过再按一次就取消，冒号后的空格一并去掉', () {
    final TextEditingValue r =
        toggleComment(_v('# a\n# b', 0, 7), prefix: '#');
    expect(r.text, 'a\nb');
  });

  test('一半注释一半没有：统一加，不去重', () {
    final TextEditingValue r =
        toggleComment(_v('# a\nb', 0, 5), prefix: '#');
    expect(r.text, '# # a\n# b');
  });

  test('空白行不处理，不留尾随注释', () {
    final TextEditingValue r =
        toggleComment(_v('a\n\nb', 0, 4), prefix: '//');
    expect(r.text, '// a\n\n// b');
  });

  test('没有选区只动光标那一行，光标跟着前缀走', () {
    final TextEditingValue r = toggleComment(_v('x = 1\ny = 2', 8), prefix: '#');
    expect(r.text, 'x = 1\n# y = 2');
    expect(r.selection.isCollapsed, isTrue);
    expect(r.selection.baseOffset, 10); // 原 8 + "# " 两个字符
  });

  test('C 的行注释取消后恢复原样', () {
    final TextEditingValue r =
        toggleComment(_v('// int a;\n// int b;', 0, 19), prefix: '//');
    expect(r.text, 'int a;\nint b;');
  });

  test('已经注释的行如果再选进来（含空行）也能正确取消', () {
    final TextEditingValue r =
        toggleComment(_v('// a\n\n// b', 0, 11), prefix: '//');
    expect(r.text, 'a\n\nb');
  });

  test('全空白的选区什么都不做', () {
    final TextEditingValue r = toggleComment(_v('  \n\t', 0, 4), prefix: '#');
    expect(r.text, '  \n\t');
  });
}

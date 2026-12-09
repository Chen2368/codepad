import 'package:flutter/services.dart';

/// 自动配全：输入 `(` / `[` / `{` / `"` / `'` 时自动补上另一半；
/// 光标后面正好已经是那个右字符时，输入右字符只是跳过去，不会多打一个。
///
/// 只处理「光标处插入单个字符、无选区、无输入法组合」的情况，
/// 避免和平板输入法、粘贴、多字符输入打架。
class AutoPairFormatter extends TextInputFormatter {
  AutoPairFormatter({
    this.brackets = const <String, String>{
      '(': ')',
      '[': ']',
      '{': '}',
      '"': '"',
      "'": "'",
    },
  });

  /// 左字符 → 右字符。
  final Map<String, String> brackets;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.composing.isValid || !newValue.selection.isCollapsed) {
      return newValue;
    }
    if (!oldValue.selection.isCollapsed) {
      return newValue;
    }
    final int caret = newValue.selection.baseOffset;
    if (newValue.text.length != oldValue.text.length + 1 ||
        caret != oldValue.selection.baseOffset + 1) {
      return newValue;
    }
    final String added = newValue.text[caret - 1];
    final int oldCaret = oldValue.selection.baseOffset;

    // 1) 输入的是右字符，且光标后面正好就是它 → 跳过去。
    if (brackets.containsValue(added) &&
        oldCaret < oldValue.text.length &&
        oldValue.text[oldCaret] == added) {
      return TextEditingValue(
        text: oldValue.text,
        selection: TextSelection.collapsed(offset: oldCaret + 1),
      );
    }

    // 2) 输入的是左字符 → 在光标后补右字符。
    final String? closer = brackets[added];
    if (closer == null) {
      return newValue;
    }
    // 紧挨着字母/数字时引号不配全（想打 `it's` 不会变成 `it''s`）。
    if (added == '"' || added == "'") {
      if (oldCaret >= 1 && _isWordChar(oldValue.text[oldCaret - 1])) {
        return newValue;
      }
      if (oldCaret < oldValue.text.length &&
          _isWordChar(oldValue.text[oldCaret])) {
        return newValue;
      }
    }
    // 下一个字符是右括号时也不要配对（`f()` 后面再打 `(` 不该变 `f(())`）。
    if (oldCaret < oldValue.text.length &&
        _isCloserChar(oldValue.text[oldCaret])) {
      return newValue;
    }

    final String text = '${newValue.text.substring(0, caret)}'
        '$closer${newValue.text.substring(caret)}';
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
    );
  }

  bool _isCloserChar(String char) {
    final int code = char.codeUnitAt(0);
    return code == 0x29 || // )
        code == 0x5D || // ]
        code == 0x7D || // }
        char == '"' ||
        char == "'";
  }

  bool _isWordChar(String char) {
    final int code = char.codeUnitAt(0);
    return (code >= 0x30 && code <= 0x39) ||
        (code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A) ||
        code == 0x5F;
  }
}
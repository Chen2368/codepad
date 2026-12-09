import 'dart:math' as math;

import 'package:flutter/services.dart';

/// 一个缩进单位：4 个空格，和符号条、自动缩进保持一致。
const String kIndentUnit = '    ';

/// Tab：整块缩进。
///
/// * 光标没有选区：在光标处插入一个缩进单位。
/// * 有选区：选区覆盖的每一行前面都加一个缩进单位，选完仍是那几行（含新缩进）。
///
/// 纯函数，不碰界面，方便单测。
TextEditingValue indentSelection(
  TextEditingValue value, {
  String unit = kIndentUnit,
}) {
  if (!value.selection.isValid) {
    return value;
  }
  final String text = value.text;

  if (value.selection.isCollapsed) {
    final int offset = value.selection.baseOffset.clamp(0, text.length);
    return TextEditingValue(
      text: text.substring(0, offset) + unit + text.substring(offset),
      selection: TextSelection.collapsed(offset: offset + unit.length),
    );
  }

  final int start = math.min(value.selection.start, value.selection.end);
  final int end = math.max(value.selection.start, value.selection.end);
  final int blockStart = lineStartAt(text, start);
  final int blockEnd = lineEndAt(text, end);

  final List<int> starts = _lineStartsIn(text, blockStart, blockEnd);
  final StringBuffer out = StringBuffer();
  int cursor = 0;
  for (final int position in starts) {
    out.write(text.substring(cursor, position));
    out.write(unit);
    cursor = position;
  }
  out.write(text.substring(cursor));

  final int added = unit.length * starts.length;
  return TextEditingValue(
    text: out.toString(),
    selection: TextSelection(
      baseOffset: blockStart,
      extentOffset: blockEnd + added,
    ),
  );
}

/// Shift+Tab：整块反缩进。
///
/// * 光标没有选区：删掉光标所在行行首的一个缩进单位（光标前的空格）。
/// * 有选区：选区覆盖的每一行都去掉行首的一个缩进单位。
TextEditingValue outdentSelection(
  TextEditingValue value, {
  String unit = kIndentUnit,
}) {
  if (!value.selection.isValid) {
    return value;
  }
  final String text = value.text;

  if (value.selection.isCollapsed) {
    final int offset = value.selection.baseOffset.clamp(0, text.length);
    final int lineStart = lineStartAt(text, offset);
    int removable = 0;
    while (removable < unit.length &&
        lineStart + removable < offset &&
        text.codeUnitAt(lineStart + removable) == 0x20) {
      removable++;
    }
    if (removable == 0) {
      // 行首是 Tab 的话，删掉那一个字符也算反缩进
      if (lineStart < offset && text.codeUnitAt(lineStart) == 0x09) {
        removable = 1;
      }
    }
    if (removable == 0) {
      return value;
    }
    return TextEditingValue(
      text: text.substring(0, lineStart) +
          text.substring(lineStart + removable),
      selection: TextSelection.collapsed(offset: offset - removable),
    );
  }

  final int start = math.min(value.selection.start, value.selection.end);
  final int end = math.max(value.selection.start, value.selection.end);
  final int blockStart = lineStartAt(text, start);
  final int blockEnd = lineEndAt(text, end);

  final List<int> starts = _lineStartsIn(text, blockStart, blockEnd);
  final StringBuffer out = StringBuffer();
  int cursor = 0;
  int removedTotal = 0;
  for (final int position in starts) {
    final int removable = _removableAt(text, position, unit.length);
    out.write(text.substring(cursor, position));
    cursor = position + removable;
    removedTotal += removable;
  }
  out.write(text.substring(cursor));

  return TextEditingValue(
    text: out.toString(),
    selection: TextSelection(
      baseOffset: blockStart,
      extentOffset: blockEnd - removedTotal,
    ),
  );
}

/// 行首可以去掉几个字符（最多 [limit] 个）：优先连续空格，其次单个 Tab。
int _removableAt(String text, int lineStart, int limit) {
  int count = 0;
  while (count < limit &&
      lineStart + count < text.length &&
      text.codeUnitAt(lineStart + count) == 0x20) {
    count++;
  }
  if (count == 0 &&
      lineStart < text.length &&
      text.codeUnitAt(lineStart) == 0x09) {
    return 1;
  }
  return count;
}

/// [offset] 所在行的行首偏移。
int lineStartAt(String text, int offset) {
  final int clamped = offset.clamp(0, text.length);
  final int index = clamped == 0 ? -1 : text.lastIndexOf('\n', clamped - 1);
  return index < 0 ? 0 : index + 1;
}

/// [offset] 所在行的行尾偏移（不含换行符）。
///
/// [offset] 恰好落在行首（即前一个字符是换行）时，返回 0 长度那一行的行尾。
int lineEndAt(String text, int offset) {
  final int clamped = offset.clamp(0, text.length);
  final int index = text.indexOf('\n', clamped);
  return index < 0 ? text.length : index;
}

/// [blockStart, blockEnd) 范围内每一行的行首偏移。
///
/// 空行不收集：给空行加缩进只会在文件里留下看不见的尾随空格，Python 里还可能
/// 触发「空白行有缩进」的告警。
List<int> _lineStartsIn(String text, int blockStart, int blockEnd) {
  final List<int> starts = <int>[];
  int position = blockStart;
  while (position <= blockEnd && position <= text.length) {
    final int lineEnd = lineEndAt(text, position);
    if (lineEnd > position) {
      starts.add(position);
    }
    if (lineEnd >= blockEnd || lineEnd >= text.length) {
      break;
    }
    position = lineEnd + 1;
  }
  return starts;
}

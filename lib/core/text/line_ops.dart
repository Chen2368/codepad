import 'dart:math' as math;

import 'package:flutter/services.dart';

import 'indent_selection.dart';

/// 选区覆盖的整行范围：[start] 是首行行首，[end] 是末行行尾（不含换行）。
({int start, int end}) lineBlockOf(String text, TextSelection selection) {
  final int base = selection.baseOffset.clamp(0, text.length);
  final int extent = selection.extentOffset.clamp(0, text.length);
  final int start = math.min(base, extent);
  final int end = math.max(base, extent);
  final int blockStart = lineStartAt(text, start);
  final int blockEnd = (end > start &&
          end <= text.length &&
          text.codeUnitAt(end - 1) == 0x0A)
      ? end - 1
      : lineEndAt(text, end);
  return (start: blockStart, end: blockEnd);
}

/// 复制选区覆盖的行（没选区就复制光标那一行），光标落在新复制出来的那一份上。
TextEditingValue duplicateLines(TextEditingValue value) {
  if (!value.selection.isValid) {
    return value;
  }
  final String text = value.text;
  if (text.isEmpty) {
    return value;
  }
  final ({int start, int end}) block = lineBlockOf(text, value.selection);
  final String body = text.substring(block.start, block.end);
  final String inserted = '\n$body';
  final String newText =
      text.substring(0, block.end) + inserted + text.substring(block.end);
  return TextEditingValue(
    text: newText,
    selection: _shift(value.selection, inserted.length),
  );
}

/// 删除选区覆盖的行（没选区就删光标那一行），光标落在原位（不超过新文本长度）。
TextEditingValue deleteLines(TextEditingValue value) {
  if (!value.selection.isValid) {
    return value;
  }
  final String text = value.text;
  if (text.isEmpty) {
    return value;
  }
  final ({int start, int end}) block = lineBlockOf(text, value.selection);
  final int cutEnd =
      block.end < text.length ? block.end + 1 : block.end; // 连换行一起删
  final String newText =
      text.substring(0, block.start) + text.substring(cutEnd);
  final int caret = block.start.clamp(0, newText.length);
  return TextEditingValue(
    text: newText,
    selection: TextSelection.collapsed(offset: caret),
  );
}

/// 把选区覆盖的行整体上移一行；到文件头就不动。
TextEditingValue moveLinesUp(TextEditingValue value) {
  if (!value.selection.isValid) {
    return value;
  }
  final String text = value.text;
  final ({int start, int end}) block = lineBlockOf(text, value.selection);
  if (block.start == 0) {
    return value;
  }
  final int prevStart = lineStartAt(text, block.start - 1);
  final String prevLine = text.substring(prevStart, block.start - 1);
  final String body = text.substring(block.start, block.end);
  final String newText =
      '${text.substring(0, prevStart)}$body\n$prevLine${text.substring(block.end)}';
  return TextEditingValue(
    text: newText,
    selection: _shift(value.selection, -(prevLine.length + 1)),
  );
}

/// 把选区覆盖的行整体下移一行；到文件尾就不动。
TextEditingValue moveLinesDown(TextEditingValue value) {
  if (!value.selection.isValid) {
    return value;
  }
  final String text = value.text;
  final ({int start, int end}) block = lineBlockOf(text, value.selection);
  if (block.end >= text.length) {
    return value;
  }
  final int nextEnd = lineEndAt(text, block.end + 1);
  final String nextLine = text.substring(block.end + 1, nextEnd);
  final String body = text.substring(block.start, block.end);
  final String newText =
      '${text.substring(0, block.start)}$nextLine\n$body${text.substring(nextEnd)}';
  return TextEditingValue(
    text: newText,
    selection: _shift(value.selection, nextLine.length + 1),
  );
}

/// 选区两端按同一个位移移动，且夹在新文本范围内。
TextSelection _shift(TextSelection selection, int delta) {
  return TextSelection(
    baseOffset: selection.baseOffset + delta,
    extentOffset: selection.extentOffset + delta,
  );
}

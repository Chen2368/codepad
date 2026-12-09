import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../../data/models/program_language.dart';
import 'indent_selection.dart';

/// 这个语言的「行注释」前缀：Python 用 `#`，C / C++ 用 `//`。
///
/// 语言未知时按 `//` 处理（编辑器里最不容易一眼看错的写法）。
String commentPrefixFor(ProgramLanguage? language) {
  return language == ProgramLanguage.python ? '#' : '//';
}

/// 注释 / 取消注释：整块切换，和 VS Code 的 Ctrl+/ 一个意思。
///
/// * 选区覆盖的每一行都处理；没有选区就只处理光标那一行。
/// * 只有当**所有**有内容的行都已经带前缀时才取消注释，否则统一加上前缀
///   —— 混合状态（一半注释一半没注释）下按「加注释」处理，符合直觉。
/// * 前缀插在行首缩进之后，缩进不动；空白行原样保留，不会平白多出 `// `。
///
/// 纯函数，方便单测。
TextEditingValue toggleComment(
  TextEditingValue value, {
  required String prefix,
}) {
  if (!value.selection.isValid || prefix.isEmpty) {
    return value;
  }
  final String text = value.text;
  final TextSelection selection = value.selection;
  final bool collapsed = selection.isCollapsed;

  final int start = collapsed
      ? selection.baseOffset.clamp(0, text.length)
      : math.min(selection.start, selection.end);
  final int end = collapsed
      ? start
      : math.max(selection.start, selection.end);

  final int blockStart = lineStartAt(text, start);
  // 选区正好停在下一行行首时，那一行不算进来
  final int blockEnd = (!collapsed &&
          end > start &&
          end <= text.length &&
          text.codeUnitAt(end - 1) == 0x0A)
      ? end - 1
      : lineEndAt(text, end);

  final String block = text.substring(blockStart, blockEnd);
  final List<String> parts = block.split('\n');

  bool hasContent = false;
  bool allCommented = true;
  for (final String part in parts) {
    final int fns = _firstNonSpace(part);
    if (fns >= part.length) {
      continue; // 空白行不参与判断
    }
    hasContent = true;
    if (!part.substring(fns).startsWith(prefix)) {
      allCommented = false;
      break;
    }
  }
  if (!hasContent) {
    return value;
  }

  final List<String> updated = <String>[];
  final List<int> deltas = <int>[];
  for (final String part in parts) {
    final int fns = _firstNonSpace(part);
    if (fns >= part.length) {
      updated.add(part);
      deltas.add(0);
      continue;
    }
    if (allCommented) {
      String rest = part.substring(fns + prefix.length);
      if (rest.startsWith(' ')) {
        rest = rest.substring(1);
      }
      final String line = part.substring(0, fns) + rest;
      updated.add(line);
      deltas.add(line.length - part.length);
    } else {
      final String line =
          '${part.substring(0, fns)}$prefix ${part.substring(fns)}';
      updated.add(line);
      deltas.add(line.length - part.length);
    }
  }

  final String newBlock = updated.join('\n');
  final String newText =
      text.substring(0, blockStart) + newBlock + text.substring(blockEnd);

  TextSelection newSelection;
  if (collapsed) {
    // 光标所在行在块内的位置；改变只作用在行首缩进之后，缩进里的光标不挪
    final int caretInBlock = start - blockStart;
    int cursor = 0;
    int mapped = caretInBlock;
    for (int i = 0; i < parts.length; i++) {
      final int lineLength = parts[i].length;
      if (caretInBlock <= cursor + lineLength) {
        final int fns = _firstNonSpace(parts[i]);
        final int column = caretInBlock - cursor;
        mapped = column >= fns ? cursor + column + deltas[i] : cursor + column;
        break;
      }
      cursor += lineLength + 1;
    }
    newSelection = TextSelection.collapsed(
      offset: (blockStart + mapped).clamp(0, newText.length),
    );
  } else {
    newSelection = TextSelection(
      baseOffset: blockStart,
      extentOffset: blockStart + newBlock.length,
    );
  }

  return TextEditingValue(text: newText, selection: newSelection);
}

/// 行内第一个非空白字符的下标（全是空白时等于长度）。
int _firstNonSpace(String line) {
  int i = 0;
  while (i < line.length) {
    final int unit = line.codeUnitAt(i);
    if (unit != 0x20 && unit != 0x09) {
      break;
    }
    i++;
  }
  return i;
}

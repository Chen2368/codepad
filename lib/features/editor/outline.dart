import 'package:flutter/foundation.dart';

import '../../data/models/program_language.dart';

/// 大纲条目的类型，决定图标与配色。
enum OutlineKind { function, type, method }

/// 编辑器「大纲」里的一行：函数、类或结构体。
@immutable
class OutlineEntry {
  const OutlineEntry({
    required this.label,
    required this.line,
    this.detail = '',
    this.depth = 0,
    this.kind = OutlineKind.function,
  });

  /// 显示名，如 `average`。
  final String label;

  /// 1 起算的行号，点击后跳到这一行。
  final int line;

  /// 附加说明（C 语言是参数表，Python 是括号里的参数）。
  final String detail;

  /// 缩进层级：类里的方法比类深一层。
  final int depth;

  final OutlineKind kind;

  @override
  String toString() => 'OutlineEntry($label@$line, depth=$depth, $kind)';
}

/// 从源码里抽出函数/类列表。纯函数，方便单测。
///
/// 只做「够用」的识别：不处理宏拼接、不处理多行参数表的函数名之外的细节。
/// 目标是把长文件里跳来跳去这件事变简单，不是做完整的语法分析。
List<OutlineEntry> extractOutline(
  String source,
  ProgramLanguage? language,
) {
  switch (language) {
    case ProgramLanguage.python:
      return _pythonOutline(source);
    case ProgramLanguage.c:
    case ProgramLanguage.cpp:
      return _cOutline(source);
    case null:
      return const <OutlineEntry>[];
  }
}

/// 把制表符按 4 空格折算，避免混用 Tab 与空格时算错层级。
int _indentWidth(String line) {
  int width = 0;
  for (final int unit in line.codeUnits) {
    if (unit == 0x09) {
      width += 4 - (width % 4);
    } else if (unit == 0x20) {
      width += 1;
    } else {
      break;
    }
  }
  return width;
}

const int _maxDepth = 3;

final RegExp _pyDef =
    RegExp(r'^(?:async\s+)?def\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(([^)]*)');
final RegExp _pyClass = RegExp(r'^class\s+([A-Za-z_][A-Za-z0-9_]*)');

List<OutlineEntry> _pythonOutline(String source) {
  final List<OutlineEntry> entries = <OutlineEntry>[];
  String? openTriple; // 非空表示正处在这个三引号字符串里。

  final List<String> lines = source.split('\n');
  for (int i = 0; i < lines.length; i++) {
    final String raw = lines[i];
    final String trimmed = raw.trim();

    // 三引号字符串里的内容不算代码，但仍要跟踪它的开合。
    if (openTriple != null) {
      if (_countOccurrences(raw, openTriple).isOdd) {
        openTriple = null;
      }
      continue;
    }
    if (trimmed.isEmpty || trimmed.startsWith('#')) {
      continue;
    }
    final String? unclosed = _unclosedTriple(trimmed);
    if (unclosed != null) {
      openTriple = unclosed;
      continue;
    }

    final int depth = (_indentWidth(raw) ~/ 4).clamp(0, _maxDepth);
    final Match? def = _pyDef.firstMatch(trimmed);
    if (def != null) {
      entries.add(OutlineEntry(
        label: def.group(1)!,
        line: i + 1,
        detail: '(${def.group(2)!.trim()})',
        depth: depth,
        kind: depth > 0 ? OutlineKind.method : OutlineKind.function,
      ));
      continue;
    }
    final Match? cls = _pyClass.firstMatch(trimmed);
    if (cls != null) {
      entries.add(OutlineEntry(
        label: cls.group(1)!,
        line: i + 1,
        depth: depth,
        kind: OutlineKind.type,
      ));
    }
  }
  return entries;
}

/// 返回本行开始、且没有在本行内闭合的那个三引号定界符。
String? _unclosedTriple(String line) {
  for (final String delim in <String>['"""', "'''"]) {
    final int count = _countOccurrences(line, delim);
    if (count.isOdd) {
      return delim;
    }
    if (count > 0) {
      // 出现过但成对，说明这段字符串在本行内就结束了。
      return null;
    }
  }
  return null;
}

int _countOccurrences(String haystack, String needle) {
  if (needle.isEmpty) {
    return 0;
  }
  int count = 0;
  int index = haystack.indexOf(needle);
  while (index >= 0) {
    count++;
    index = haystack.indexOf(needle, index + needle.length);
  }
  return count;
}

/// C / C++ 的函数定义、结构体与 typedef 结构体。
final RegExp _cFunction = RegExp(
  r'^[A-Za-z_][A-Za-z0-9_\s\*&:<>,]*?\b([A-Za-z_][A-Za-z0-9_]*)\s*\(([^;{}()]*)\)\s*\{?$',
);
final RegExp _cStruct = RegExp(r'^(?:typedef\s+)?struct\s+([A-Za-z_][A-Za-z0-9_]*)');
final RegExp _cTypeDefNamed = RegExp(r'^typedef\b.*\b([A-Za-z_][A-Za-z0-9_]*)\s*;$');

const Set<String> _cControlWords = <String>{
  'if',
  'for',
  'while',
  'switch',
  'return',
  'else',
  'do',
  'sizeof',
  'case',
  'catch',
};

List<OutlineEntry> _cOutline(String source) {
  final List<OutlineEntry> entries = <OutlineEntry>[];
  bool inBlockComment = false;

  final List<String> lines = source.split('\n');
  for (int i = 0; i < lines.length; i++) {
    final String raw = lines[i];
    String trimmed = raw.trim();

    if (inBlockComment) {
      final int end = trimmed.indexOf('*/');
      if (end < 0) {
        continue;
      }
      inBlockComment = false;
      trimmed = trimmed.substring(end + 2).trim();
      if (trimmed.isEmpty) {
        continue;
      }
    }
    if (trimmed.startsWith('//')) {
      continue;
    }
    final int blockStart = trimmed.indexOf('/*');
    if (blockStart >= 0 && !trimmed.contains('*/')) {
      inBlockComment = true;
      trimmed = trimmed.substring(0, blockStart).trim();
      if (trimmed.isEmpty) {
        continue;
      }
    }
    if (trimmed.isEmpty) {
      continue;
    }

    final Match? struct = _cStruct.firstMatch(trimmed);
    if (struct != null) {
      entries.add(OutlineEntry(
        label: struct.group(1)!,
        line: i + 1,
        detail: 'struct',
        kind: OutlineKind.type,
      ));
      continue;
    }

    final Match? fn = _cFunction.firstMatch(trimmed);
    if (fn != null) {
      final String name = fn.group(1)!;
      if (!_cControlWords.contains(name)) {
        entries.add(OutlineEntry(
          label: name,
          line: i + 1,
          detail: '(${fn.group(2)!.trim()})',
        ));
        continue;
      }
    }

    final Match? alias = _cTypeDefNamed.firstMatch(trimmed);
    if (alias != null) {
      entries.add(OutlineEntry(
        label: alias.group(1)!,
        line: i + 1,
        detail: 'typedef',
        kind: OutlineKind.type,
      ));
    }
  }
  return entries;
}

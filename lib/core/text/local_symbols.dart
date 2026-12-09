import 'completion.dart';
import '../../data/models/program_language.dart';
import '../../data/models/source_file.dart';

/// 从**当前文件**里抽出名字（函数、类、变量、结构体、宏），做成补全候选。
///
/// 目的很实际：平板上写第二遍 `average(...)` 时不用凭记忆敲全，
/// 打过一次的名字应该在补全条里出现。
List<CompletionItem> localCompletions(String text, ProgramLanguage? language) {
  if (language == ProgramLanguage.python) {
    return _pythonLocals(text);
  }
  if (language == ProgramLanguage.c || language == ProgramLanguage.cpp) {
    return _cLocals(text);
  }
  return const <CompletionItem>[];
}

/// 从工程的**所有源文件**里抽名字，做成「工程」补全候选。
///
/// 用它可以补到别的文件里定义过的 `average(...)` —— 平板上写多文件工程时，
/// 不用来回切文件去确认名字。同名的只留第一个（当前文件由调用方排在前面）。
List<CompletionItem> projectLocalCompletions(
  List<SourceFile> files,
  ProgramLanguage? language, {
  String? activePath,
}) {
  final Map<String, CompletionItem> found = <String, CompletionItem>{};
  for (final SourceFile file in files) {
    if (file.path == activePath) {
      continue;
    }
    final ProgramLanguage? fileLanguage = file.language ?? language;
    for (final CompletionItem item
        in localCompletions(file.content, fileLanguage)) {
      if (found.containsKey(item.label)) {
        continue;
      }
      found[item.label] = CompletionItem(
        label: item.label,
        insert: item.insert,
        detail: '工程',
      );
    }
  }
  return found.values.toList();
}

final RegExp _defRe =
    RegExp(r'^(\s*)(?:async\s+)?def\s+([A-Za-z_][A-Za-z0-9_]*)');
final RegExp _classRe = RegExp(r'^(\s*)class\s+([A-Za-z_][A-Za-z0-9_]*)');
final RegExp _assignRe =
    RegExp(r'^(\s*)([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)');
final RegExp _forRe =
    RegExp(r'^(\s*)for\s+([A-Za-z_][A-Za-z0-9_]*)\s+in\s');

List<CompletionItem> _pythonLocals(String text) {
  final Map<String, CompletionItem> found = <String, CompletionItem>{};
  bool inTriple = false;
  for (final String line in text.split('\n')) {
    final String trimmed = line.trimLeft();
    if (trimmed.isEmpty) {
      continue;
    }
    if (inTriple) {
      if (_hasUnclosedTriple(line)) {
        inTriple = false;
      }
      continue;
    }
    if (_hasUnclosedTriple(line)) {
      inTriple = true;
      continue;
    }
    if (trimmed.startsWith('#')) {
      continue;
    }
    final RegExpMatch? def = _defRe.firstMatch(line);
    if (def != null) {
      final String name = def.group(2)!;
      found.putIfAbsent(
        name,
        () => CompletionItem(label: name, insert: '$name()', detail: '本文件函数'),
      );
      continue;
    }
    final RegExpMatch? cls = _classRe.firstMatch(line);
    if (cls != null) {
      final String name = cls.group(2)!;
      found.putIfAbsent(
        name,
        () => CompletionItem(label: name, insert: '$name()', detail: '本文件类'),
      );
      continue;
    }
    final RegExpMatch? loop = _forRe.firstMatch(line);
    if (loop != null) {
      final String name = loop.group(2)!;
      found.putIfAbsent(
        name,
        () => CompletionItem(label: name, insert: name, detail: '循环变量'),
      );
      continue;
    }
    final RegExpMatch? assign = _assignRe.firstMatch(line);
    if (assign != null) {
      final String name = assign.group(2)!;
      if (_ignoredPythonNames.contains(name)) {
        continue;
      }
      found.putIfAbsent(
        name,
        () => CompletionItem(label: name, insert: name, detail: '本文件变量'),
      );
    }
  }
  return _finish(found);
}

const Set<String> _ignoredPythonNames = <String>{
  'self',
  'cls',
  'True',
  'False',
  'None',
  'return',
  'print',
};

final RegExp _cFunctionRe = RegExp(
  r'^\s*(?:static\s+|inline\s+|extern\s+|const\s+)*'
  r'[A-Za-z_][A-Za-z0-9_]*[\s\*]+([A-Za-z_][A-Za-z0-9_]*)\s*\([^;]*\)\s*\{',
);
final RegExp _cStructRe = RegExp(
  r'^\s*(?:typedef\s+)?struct\s+([A-Za-z_][A-Za-z0-9_]*)',
);
final RegExp _cTypedefRe = RegExp(
  r'^\s*typedef\b.*\b([A-Za-z_][A-Za-z0-9_]*)\s*;$',
);
final RegExp _cDefineRe = RegExp(r'^\s*#define\s+([A-Za-z_][A-Za-z0-9_]*)');
final RegExp _cVarRe = RegExp(
  r'^\s*(?:static\s+|const\s+)*[A-Za-z_][A-Za-z0-9_]*[\s\*]+'
  r'([A-Za-z_][A-Za-z0-9_]*)\s*(?:=|;)',
);

const Set<String> _cControlWords = <String>{
  'if',
  'for',
  'while',
  'switch',
  'return',
  'sizeof',
  'else',
  'do',
  'case',
};

List<CompletionItem> _cLocals(String text) {
  final Map<String, CompletionItem> found = <String, CompletionItem>{};
  bool inBlockComment = false;
  for (final String line in text.split('\n')) {
    final String trimmed = line.trimLeft();
    if (inBlockComment) {
      final int close = line.indexOf('*/');
      if (close >= 0) {
        inBlockComment = false;
      }
      continue;
    }
    final int open = line.indexOf('/*');
    if (open >= 0 && line.indexOf('*/', open) < 0) {
      inBlockComment = true;
      continue;
    }
    if (trimmed.isEmpty || trimmed.startsWith('//')) {
      continue;
    }
    final RegExpMatch? define = _cDefineRe.firstMatch(line);
    if (define != null) {
      final String name = define.group(1)!;
      found.putIfAbsent(
        name,
        () => CompletionItem(label: name, insert: name, detail: '本文件宏'),
      );
      continue;
    }
    final RegExpMatch? fn = _cFunctionRe.firstMatch(line);
    if (fn != null) {
      final String name = fn.group(1)!;
      if (_cControlWords.contains(name)) {
        continue;
      }
      found.putIfAbsent(
        name,
        () => CompletionItem(label: name, insert: '$name()', detail: '本文件函数'),
      );
      continue;
    }
    final RegExpMatch? st = _cStructRe.firstMatch(line);
    if (st != null) {
      final String name = st.group(1)!;
      found.putIfAbsent(
        name,
        () => CompletionItem(label: name, insert: name, detail: '本文件结构体'),
      );
      continue;
    }
    final RegExpMatch? td = _cTypedefRe.firstMatch(line);
    if (td != null) {
      final String name = td.group(1)!;
      found.putIfAbsent(
        name,
        () => CompletionItem(label: name, insert: name, detail: '本文件类型'),
      );
      continue;
    }
    if (line.contains('(')) {
      continue;
    }
    final RegExpMatch? variable = _cVarRe.firstMatch(line);
    if (variable != null) {
      final String name = variable.group(1)!;
      found.putIfAbsent(
        name,
        () => CompletionItem(label: name, insert: name, detail: '本文件变量'),
      );
    }
  }
  return _finish(found);
}

List<CompletionItem> _finish(Map<String, CompletionItem> found) {
  final List<CompletionItem> items = found.values.toList();
  // 短名字（a、x）常是循环变量，排在后面，别挤掉真正想补的函数名。
  items.sort((CompletionItem a, CompletionItem b) {
    if (a.insert.endsWith(')') != b.insert.endsWith(')')) {
      return a.insert.endsWith(')') ? -1 : 1;
    }
    return a.label.length.compareTo(b.label.length);
  });
  return items.take(40).toList();
}

/// 本行里是否留下了未闭合的三引号（`"""` 或 `'''`）。
bool _hasUnclosedTriple(String line) {
  bool inside = false;
  int index = 0;
  while (index < line.length) {
    if (!inside && index + 2 < line.length && line.startsWith('"""', index)) {
      inside = true;
      index += 3;
      continue;
    }
    if (!inside && index + 2 < line.length && line.startsWith("'''", index)) {
      inside = true;
      index += 3;
      continue;
    }
    if (inside && index + 2 <= line.length && line.startsWith('"""', index)) {
      inside = false;
      index += 3;
      continue;
    }
    if (inside && index + 2 <= line.length && line.startsWith("'''", index)) {
      inside = false;
      index += 3;
      continue;
    }
    index++;
  }
  return inside;
}
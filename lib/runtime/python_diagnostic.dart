/// Python 报错（traceback）解析：把 `File "x.py", line N` 变成可点击跳行的诊断。
///
/// 与 C 的差别：C 的报错本身就是 `file:line: error: msg` 一行；
/// Python 的 traceback 是「多行 + 最后一行的异常类型」，所以要两段式：
/// 记下最后一个 `File "...", line N`，再和末尾的 `XxxError: msg` 配对。
library;

import 'compile_diagnostic.dart';

/// Python 常见异常的「人话」解释。
const Map<String, String> _pythonHints = <String, String>{
  'SyntaxError': '语法错误：检查这一行的括号、引号、冒号是否配对；'
      'Python 对缩进和符号很敏感。',
  'IndentationError': '缩进不一致：同一层代码的空格数要相同（建议统一 4 个空格，'
      '不要混用 Tab）。',
  'TabError': 'Tab 和空格混用：把这一行的缩进改成纯空格。',
  'NameError': '用了未定义的名字：检查拼写，或先给它赋值 / import。',
  'UnboundLocalError': '变量在赋值前就被使用：函数里用到它之前要赋值。',
  'TypeError': '类型不匹配：常见于把字符串和数字相加、或少传/多传参数。',
  'ValueError': '值的范围不对：例如 int("abc")、range 参数为负。',
  'ZeroDivisionError': '除以 0：先判断除数不为 0。',
  'IndexError': '下标越界：列表长度为 n 时，合法下标是 0..n-1。',
  'KeyError': '字典里没有这个键：用 dict.get(k) 或先判断 k in dict。',
  'AttributeError': '对象没有这个属性/方法：检查名字拼写，或对象类型不对。',
  'ModuleNotFoundError': '找不到模块：名字拼错，或该第三方库未随 App 打包'
      '（本项目只内置标准库）。',
  'ImportError': '导入失败：检查模块名，或该库未内置。',
  'RecursionError': '递归太深：检查递归的终止条件。',
  'FileNotFoundError': '文件不存在：平板上的路径与电脑不同，'
      '建议用相对路径或先确认文件已创建。',
  'AssertionError': 'assert 断言失败：说明程序走到了不该到的分支。',
  'StopIteration': '迭代器已耗尽：检查 next() 的用法。',
  'RuntimeError': '运行时错误：看具体信息，常见于改了正在遍历的集合。',
};

/// 同一个异常类型下，不同消息的修法差别很大，所以再按消息细化一层。
/// 返回 null 表示没有更具体的建议，沿用按类型的通用提示。
String? _refineHint(String typeName, String message) {
  final String m = message.toLowerCase();

  if (typeName == 'SyntaxError') {
    if (m.contains("expected ':'")) {
      return '这一行末尾少了冒号 `:` —— if / for / while / def / class 后面都要有冒号。';
    }
    if (m.contains('was never closed') ||
        m.contains('unexpected eof') ||
        m.contains('unmatched')) {
      return '括号或引号没有配对：数一下 ( ) [ ] { } 和 " \' 是不是成对。';
    }
    if (m.contains('unterminated string') ||
        m.contains('eol while scanning string literal')) {
      return '字符串的引号没有闭合：这一行的 " 或 \' 少了一半。';
    }
    if (m.contains('invalid character') ||
        m.contains('invalid non-printable') ||
        m.contains('invalid decimal literal')) {
      return '出现了非法字符：中文标点（， ： ； （ ） " "）或全角空格，都要换成英文半角。';
    }
    if (m.contains('invalid syntax')) {
      return '这行语法不通：常见原因是少了括号/冒号、多打了字符，或上一行的括号没闭合。';
    }
    return null;
  }

  if (typeName == 'IndentationError') {
    if (m.contains('expected an indented block')) {
      return '冒号的下一行必须缩进（通常 4 个空格）。';
    }
    if (m.contains('unexpected indent')) {
      return '这一行缩进多了：它和上一行是同级的，不该再缩进。';
    }
    if (m.contains('unindent does not match')) {
      return '回退缩进的空格数对不上上一层：检查这一行行首空格数。';
    }
    return null;
  }

  if (typeName == 'TypeError') {
    if (m.contains('can only concatenate str')) {
      return '字符串不能直接和数字相加：用 str(n) 或改成 f-string（f"{s}{n}"）。';
    }
    if (m.contains('not supported between instances')) {
      return '两个不同类型的数据不能比较大小：先统一类型（例如都转成 int）。';
    }
    if (m.contains('takes') && m.contains('argument')) {
      return '函数调用时参数个数或名字不对：对照 def 的定义看一下。';
    }
    if (m.contains("'str' object is not callable")) {
      return '你把字符串当函数用了：去掉后面多余的一对括号，或者检查变量是不是覆盖了函数名。';
    }
    return null;
  }

  if (typeName == 'NameError') {
    final RegExpMatch? hit =
        RegExp(r"name '([^']+)' is not defined").firstMatch(message);
    if (hit != null) {
      final String name = hit.group(1)!;
      return '名字 $name 未定义：检查拼写，或在用之前先赋值 / import（大小写敏感）。';
    }
    return null;
  }

  if (typeName == 'AttributeError') {
    final RegExpMatch? hit =
        RegExp(r"'([^']+)' object has no attribute '([^']+)'")
            .firstMatch(message);
    if (hit != null) {
      return '${hit.group(1)} 类型没有 ${hit.group(2)} 这个方法/属性：名字拼错，或该类型本来就不支持。';
    }
    return null;
  }

  if (typeName == 'KeyError') {
    final String key = message.replaceAll(RegExp(r'''^["']|["']$'''), '');
    if (key.isNotEmpty && key.length <= 20) {
      return '字典里没有键 $key：先判断 `if k in d:` 或用 d.get($key, 默认值)。';
    }
    return null;
  }

  if (typeName == 'ModuleNotFoundError') {
    final RegExpMatch? hit =
        RegExp(r"No module named '([^']+)'").firstMatch(message);
    if (hit != null) {
      return '没有名为 ${hit.group(1)} 的模块：名字拼错，或它不是标准库'
          '（本项目只内置标准库，装不了第三方包）。';
    }
    return null;
  }

  return null;
}

/// traceback 里对某一帧的记录。
class _Frame {
  const _Frame(this.file, this.line, this.function);

  final String file;
  final int line;
  final String? function;
}

/// 标准库 / 运行时的帧对用户没有意义（跳过去也看不懂），跳转前先过滤掉。
final RegExp _nonUserPath = RegExp(
  r'(chaquopy|/lib/python|site-packages|python3\.\d+/|<frozen)',
);

bool _isUserFrame(String file) => !_nonUserPath.hasMatch(file);

/// 有状态的解析器：一个 traceback 由多行组成，要记住整条调用栈。
class PythonDiagnosticParser {
  final List<_Frame> _frames = <_Frame>[];

  /// 每次运行前调用：避免上一次运行残留的帧把新一次的输出带偏。
  void reset() {
    _frames.clear();
  }

  /// 兼容旧调用：只取最里面的那一帧（也就是真正出错的位置）。
  CompileDiagnostic? parseLine(String line) {
    final List<CompileDiagnostic> all = parseLineAll(line);
    return all.isEmpty ? null : all.last;
  }

  /// 喂入一行，返回这一行「产出」的诊断。
  ///
  /// 大多数行返回空列表；遇到异常行时会一次给出**整条调用栈**：
  /// 外层帧是「说明」级别（`↑ 调用自 foo（main.py:12）`），最里面一帧才是错误本身。
  /// 这样问题面板里点哪一帧就能跳到哪一层，不用靠控制台里的原始 traceback 找行号。
  List<CompileDiagnostic> parseLineAll(String line) {
    final String text = line.trimRight();
    if (text.isEmpty) {
      return const <CompileDiagnostic>[];
    }

    // 新的 traceback 开始：清掉上一条的帧
    if (text.startsWith('Traceback (most recent call last)')) {
      _frames.clear();
      return const <CompileDiagnostic>[];
    }

    // 帧：  File "/data/.../main.py", line 7, in <module>
    final RegExpMatch? frameMatch =
        RegExp(r'File "([^"]+)", line (\d+)(?:, in (.+))?').firstMatch(text);
    if (frameMatch != null) {
      _frames.add(_Frame(
        frameMatch.group(1)!,
        int.parse(frameMatch.group(2)!),
        frameMatch.group(3)?.trim(),
      ));
      return const <CompileDiagnostic>[];
    }

    // 异常行：ZeroDivisionError: division by zero
    final RegExpMatch? exc =
        RegExp(r'^([A-Za-z_][A-Za-z0-9_.]*)(?::\s*(.*))?$').firstMatch(text);
    if (exc == null) {
      return const <CompileDiagnostic>[];
    }
    final String typeName = exc.group(1)!.split('.').last;
    // 只认「以 Error/Exception/Warning/Interrupt/SystemExit」结尾的，避免把普通输出当异常
    if (!RegExp(r'(Error|Exception|Warning|Interrupt|SystemExit)$')
        .hasMatch(typeName)) {
      return const <CompileDiagnostic>[];
    }

    final String message = (exc.group(2) ?? '').trim();
    final List<_Frame> frames =
        _frames.where((_Frame f) => _isUserFrame(f.file)).toList();
    _frames.clear();
    if (frames.isEmpty) {
      return const <CompileDiagnostic>[]; // 没有位置信息（例如 import 阶段），不做跳转
    }

    final List<CompileDiagnostic> out = <CompileDiagnostic>[];
    for (int i = 0; i < frames.length - 1; i++) {
      final _Frame frame = frames[i];
      final String name = frame.function ?? '<module>';
      out.add(CompileDiagnostic(
        severity: DiagnosticSeverity.note,
        message: '$name() → ${frame.file.split('/').last}:${frame.line}',
        file: frame.file,
        line: frame.line,
      ));
    }

    final _Frame where = frames.last;
    out.add(CompileDiagnostic(
      severity: DiagnosticSeverity.error,
      message: message.isEmpty ? typeName : '$typeName: $message',
      file: where.file,
      line: where.line,
      column: null,
      hint: _refineHint(typeName, message) ??
          _pythonHints[typeName] ??
          'Python 抛出了 $typeName：结合上面的代码行看一下具体值。',
    ));
    return out;
  }
}

/// Python 运行前体检：把「导入了装不了的第三方库」这种必然失败的写法，在运行前就指出来。
///
/// 本项目只内置 CPython 标准库（Chaquopy 打包），`import numpy` 一定会在运行时
/// 抛 `ModuleNotFoundError`，还带一大段 traceback。运行前扫一遍 import，
/// 命中不在标准库里的模块就提示 —— 并且能点着跳到那一行。
library;

import 'compile_diagnostic.dart';

/// Python 3.10 标准库的顶层模块名（Chaquopy 内置的就是这套）。
const Set<String> pythonStdlibModules = <String>{
  '__future__', 'abc', 'aifc', 'argparse', 'array', 'ast', 'asynchat',
  'asyncio', 'asyncore', 'atexit', 'audioop', 'base64', 'bdb', 'binascii',
  'bisect', 'builtins', 'bz2', 'cProfile', 'calendar', 'cgi', 'cgitb',
  'chunk', 'cmath', 'cmd', 'code', 'codecs', 'codeop', 'collections',
  'colorsys', 'compileall', 'concurrent', 'configparser', 'contextlib',
  'contextvars', 'copy', 'copyreg', 'crypt', 'csv', 'ctypes', 'curses',
  'dataclasses', 'datetime', 'dbm', 'decimal', 'difflib', 'dis', 'distutils',
  'doctest', 'email', 'encodings', 'ensurepip', 'enum', 'errno', 'faulthandler',
  'fcntl', 'filecmp', 'fileinput', 'fnmatch', 'fractions', 'ftplib',
  'functools', 'gc', 'getopt', 'getpass', 'gettext', 'glob', 'grp', 'gzip',
  'hashlib', 'heapq', 'hmac', 'html', 'http', 'imaplib', 'imghdr', 'imp',
  'importlib', 'inspect', 'io', 'ipaddress', 'itertools', 'json', 'keyword',
  'linecache', 'locale', 'logging', 'lzma', 'mailbox', 'mailcap', 'marshal',
  'math', 'mimetypes', 'mmap', 'modulefinder', 'msilib', 'msvcrt',
  'multiprocessing', 'netrc', 'nis', 'nntplib', 'ntpath', 'numbers',
  'operator', 'optparse', 'os', 'ossaudiodev', 'pathlib', 'pdb', 'pickle',
  'pickletools', 'pipes', 'pkgutil', 'platform', 'plistlib', 'poplib', 'posix',
  'posixpath', 'pprint', 'profile', 'pstats', 'pty', 'pwd', 'py_compile',
  'pyclbr', 'pydoc', 'queue', 'quopri', 'random', 're', 'readline', 'reprlib',
  'resource', 'rlcompleter', 'runpy', 'sched', 'secrets', 'select',
  'selectors', 'shelve', 'shlex', 'shutil', 'signal', 'site', 'smtpd',
  'smtplib', 'sndhdr', 'socket', 'socketserver', 'spwd', 'sqlite3', 'sre_compile',
  'sre_constants', 'sre_parse', 'ssl', 'stat', 'statistics', 'string',
  'stringprep', 'struct', 'subprocess', 'sunau', 'symtable', 'sys',
  'sysconfig', 'syslog', 'tabnanny', 'tarfile', 'telnetlib', 'tempfile',
  'termios', 'textwrap', 'threading', 'time', 'timeit', 'tkinter', 'token',
  'tokenize', 'trace', 'traceback', 'tracemalloc', 'tty', 'turtle', 'types',
  'typing', 'unicodedata', 'unittest', 'urllib', 'uu', 'uuid', 'venv',
  'warnings', 'wave', 'weakref', 'webbrowser', 'winreg', 'winsound',
  'wsgiref', 'xdrlib', 'xml', 'xmlrpc', 'zipapp', 'zipfile', 'zipimport',
  'zlib', 'zoneinfo',
};

/// 形如 `import a, b as c`。
final RegExp _importLine = RegExp(r'^import\s+(.+)$');

/// 形如 `from a.b import c` / `from . import x` / `from .mod import y`。
final RegExp _fromLine = RegExp(r'^from\s+([A-Za-z_][A-Za-z0-9_.]*)\s+import\b');

class PythonImportLint {
  const PythonImportLint._();

  /// 扫描源码，返回最多 [limit] 条「疑似非标准库导入」的诊断。
  ///
  /// [file] 用于让诊断能跳行（传当前文件的工程内路径即可）。
  static List<CompileDiagnostic> check(
    String source, {
    required String file,
    int limit = 3,
  }) {
    final List<CompileDiagnostic> findings = <CompileDiagnostic>[];
    final List<String> lines = source.split('\n');
    bool inTriple = false;

    for (int i = 0; i < lines.length; i++) {
      if (findings.length >= limit) {
        break;
      }
      String line = lines[i];

      // 跳过三引号字符串（里面可能是 SQL、文档，不是真 import）
      final int tripleHits = _countTripleQuotes(line);
      if (inTriple) {
        if (tripleHits > 0) {
          inTriple = false;
        }
        continue;
      }
      final String? opened = _openedTriple(line);
      if (opened != null) {
        inTriple = true;
        continue;
      }

      // 去掉行尾注释
      final int hash = line.indexOf('#');
      if (hash >= 0) {
        line = line.substring(0, hash);
      }
      line = line.trim();
      if (line.isEmpty) {
        continue;
      }

      for (final String module in _modulesIn(line)) {
        if (pythonStdlibModules.contains(module)) {
          continue;
        }
        findings.add(CompileDiagnostic(
          severity: DiagnosticSeverity.warning,
          message: '导入了 $module，但它不是 Python 标准库：'
              '本项目只内置标准库，运行时会报 ModuleNotFoundError。',
          file: file,
          line: i + 1,
          hint: '换成标准库实现（例如用 math / statistics 代替 numpy 的基础运算，'
              '用 csv + 内置类型代替 pandas），或把这行删掉。',
        ));
        break; // 一行最多报一个
      }
    }
    return findings;
  }

  /// 从一行代码里取出所有「顶层模块名」。
  static List<String> _modulesIn(String line) {
    final List<String> names = <String>[];

    final RegExpMatch? imp = _importLine.firstMatch(line);
    if (imp != null) {
      for (final String part in imp.group(1)!.split(',')) {
        final String token = part.trim();
        if (token.isEmpty) {
          continue;
        }
        final String name = token.split(RegExp(r'\s+as\s+')).first.trim();
        if (name.isNotEmpty) {
          names.add(name.split('.').first);
        }
      }
      return names;
    }

    final RegExpMatch? from = _fromLine.firstMatch(line);
    if (from != null) {
      final String path = from.group(1)!;
      if (path.startsWith('.')) {
        return names; // 相对导入，一定是本工程的模块
      }
      names.add(path.split('.').first);
    }
    return names;
  }

  static int _countTripleQuotes(String line) {
    int count = 0;
    for (int i = 0; i + 2 < line.length; i++) {
      final String three = line.substring(i, i + 3);
      if (three == "'''" || three == '"""') {
        count++;
        i += 2;
      }
    }
    return count;
  }

  /// 如果这一行「开了」一个未闭合的三引号，返回引号种类。
  static String? _openedTriple(String line) {
    final int single = _indexOfTriple(line, "'''");
    final int doubled = _indexOfTriple(line, '"""');
    if (single < 0 && doubled < 0) {
      return null;
    }
    final int at = single >= 0 && doubled >= 0
        ? (single < doubled ? single : doubled)
        : (single >= 0 ? single : doubled);
    final String quote = single == at ? "'''" : '"""';
    // 同一行后面还有一对，说明是闭合的
    final int close = _indexOfTriple(line.substring(at + 3), quote);
    return close >= 0 ? null : quote;
  }

  static int _indexOfTriple(String text, String quote) => text.indexOf(quote);
}

/// 运行前体检：代码里混进了中文全角标点。
///
/// 平板上用中文输入法时，`print（"hi"）` 里的括号常常是 `（）`，
/// Python 会抛 `SyntaxError: invalid character '（' (U+FF08)`——初学者很难看懂。
/// 这里在运行前把它们逐个揪出来，并告诉用户「换成半角」。
///
/// 只在**字符串和注释之外**检查：中文注释、`print("你好，世界")` 都不该误报。
class PythonPunctLint {
  const PythonPunctLint._();

  /// 全角标点 → 对应的半角写法（`　` 是表意空格，换成普通空格）。
  static const Map<String, String> fullWidthPunctuation = <String, String>{
    '（': '(', '）': ')', '［': '[', '］': ']', '｛': '{', '｝': '}',
    '，': ',', '：': ':', '；': ';', '。': '.', '！': '!', '？': '?',
    '＝': '=', '＋': '+', '－': '-', '＊': '*', '／': '/', '＜': '<',
    '＞': '>', '％': '%', '＆': '&', '｜': '|', '＠': '@', '＃': '#',
    '＄': r'$', '＾': '^', '～': '~', '＼': r'\', '　': ' ',
    '＂': '"', '＇': "'", '｀': '`',
  };

  /// 扫描源码，返回最多 [limit] 条「这里用了全角标点」的诊断。
  static List<CompileDiagnostic> check(
    String source, {
    required String file,
    int limit = 3,
  }) {
    final List<CompileDiagnostic> findings = <CompileDiagnostic>[];
    final List<String> lines = source.split('\n');
    String? quote; // 当前所在的字符串：'  "  '''  """

    for (int i = 0; i < lines.length; i++) {
      final String line = lines[i];
      int j = 0;
      while (j < line.length) {
        if (quote == null) {
          if (line[j] == '#') {
            break; // 注释到行尾，不检查
          }
          final String three =
              j + 3 <= line.length ? line.substring(j, j + 3) : '';
          if (three == "'''" || three == '"""') {
            quote = three;
            j += 3;
            continue;
          }
          final String ch = line[j];
          if (ch == '"' || ch == "'") {
            quote = ch;
            j++;
            continue;
          }
          final String? ascii = fullWidthPunctuation[ch];
          if (ascii != null) {
            findings.add(CompileDiagnostic(
              severity: DiagnosticSeverity.error,
              message: '这里用了中文标点「$ch」，Python 只认半角写法，'
                  '运行会报 invalid character。',
              file: file,
              line: i + 1,
              hint: '把「$ch」改成半角的 $ascii'
                  '（输入法切到英文/半角再输入）。',
            ));
            if (findings.length >= limit) {
              return findings;
            }
          }
          j++;
          continue;
        }

        // 字符串内部：只找闭合引号，顺带跳过转义
        if (line[j] == r'\') {
          j += 2;
          continue;
        }
        if (quote.length == 3) {
          if (j + 3 <= line.length && line.substring(j, j + 3) == quote) {
            quote = null;
            j += 3;
            continue;
          }
          j++;
          continue;
        }
        if (line[j] == quote) {
          quote = null;
        }
        j++;
      }

      // 单引号字符串不能跨行，没闭合就当作行尾结束，避免后面整片误报
      if (quote != null && quote.length == 1) {
        quote = null;
      }
    }
    return findings;
  }
}

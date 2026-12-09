import 'package:codepad/runtime/compile_diagnostic.dart';
import 'package:codepad/runtime/python_lint.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Python import 体检', () {
    test('标准库导入不报警', () {
      const String src = '''
import os
import sys, math
from collections import Counter
from pathlib import Path
import json

print(os.name, math.pi, Path('.'))
''';
      expect(PythonImportLint.check(src, file: 'main.py'), isEmpty);
    });

    test('第三方库报警并带行号', () {
      const String src = '''
import os
import numpy as np

print(np.zeros(3))
''';
      final List<CompileDiagnostic> out =
          PythonImportLint.check(src, file: 'main.py');
      expect(out.length, 1);
      expect(out.single.line, 2);
      expect(out.single.message, contains('numpy'));
      expect(out.single.message, contains('标准库'));
      expect(out.single.file, 'main.py');
      expect(out.single.severity, DiagnosticSeverity.warning);
    });

    test('from 导入的顶层模块也会被检查', () {
      const String src = '''
from pandas import DataFrame
from .local import helper
from os.path import join
''';
      final List<CompileDiagnostic> out =
          PythonImportLint.check(src, file: 'a.py');
      expect(out.length, 1);
      expect(out.single.line, 1);
      expect(out.single.message, contains('pandas'));
    });

    test('注释里的 import 不算', () {
      const String src = '''
# import numpy as np  只是注释
import math  # from numpy import x
''';
      expect(PythonImportLint.check(src, file: 'main.py'), isEmpty);
    });

    test('三引号字符串里的 import 不算', () {
      const String src = '''
sql = """
import notamodule
from fakelib import thing
"""
import math
''';
      expect(PythonImportLint.check(src, file: 'main.py'), isEmpty);
    });

    test('最多返回 limit 条', () {
      const String src = '''
import numpy
import pandas
import torch
import matplotlib
''';
      expect(PythonImportLint.check(src, file: 'm.py', limit: 2).length, 2);
    });

    test('一行多个 import 命中一个就够', () {
      const String src = 'import os, numpy, sys\n';
      final List<CompileDiagnostic> out =
          PythonImportLint.check(src, file: 'm.py');
      expect(out.length, 1);
      expect(out.single.message, contains('numpy'));
    });

    test('常见标准库名字都在白名单里', () {
      for (final String name in <String>[
        'sys', 'os', 'math', 'random', 'datetime', 'json', 're', 'itertools',
        'collections', 'typing', 'dataclasses', 'statistics', 'decimal',
        'fractions', 'csv', 'sqlite3', 'threading', 'unittest', 'functools',
      ]) {
        expect(pythonStdlibModules.contains(name), isTrue, reason: name);
      }
    });
  });
}

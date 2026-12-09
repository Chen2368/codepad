import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

/// Python 速查条目：一个名字、一句解释、可选的示例代码。
class CheatEntry {
  const CheatEntry(this.name, this.summary, {this.code, this.isBadExample = false});

  final String name;
  final String summary;

  /// 示例代码（等宽字体显示，可整段照抄）。
  final String? code;

  /// true 表示这段代码是「故意写错」的对照例（含全角标点等，不能照抄）。
  final bool isBadExample;
}

/// 速查表的一个分组。
class CheatSection {
  const CheatSection(this.title, this.entries, {this.intro});

  final String title;
  final List<CheatEntry> entries;
  final String? intro;
}

/// 内置函数 / 常用语法 / 常见报错的速查内容。
///
/// 内容都是「照着抄就能跑」的最小例子，写死成常量便于测试（见
/// `test/python_cheatsheet_test.dart` 的完整性断言）。
const List<CheatSection> pythonCheatSheet = <CheatSection>[
  CheatSection(
    '平板上的三个坑',
    <CheatEntry>[
      CheatEntry(
        '中文标点',
        '中文输入法打出的 （） ， ： 不是 Python 的符号。点运行前会提示并跳到那一行，'
            '把输入法切到英文（半角）即可 —— 下面第二行那种写法会报 '
            'invalid character。',
        code: 'print("你好")   # 半角括号，对\nprint（"你好"）  # 全角括号，错',
        isBadExample: true,
      ),
      CheatEntry(
        'input() 从哪输入',
        '程序跑起来后，在控制台底部的 stdin 输入行敲内容、回车发送；'
            '发送 EOF（那个 ✓✓ 按钮）可以让 input() 读到文件结尾。',
        code: 'name = input("你叫什么? ")\nprint("你好, " + name)',
      ),
      CheatEntry(
        '装不了的第三方库',
        '只内置了标准库。import numpy / pandas / torch 一定失败，点运行前就会警告。',
        code: 'import math      # 标准库，可以\nimport numpy     # 第三方，不行',
        isBadExample: true,
      ),
    ],
  ),
  CheatSection(
    '语法要点',
    <CheatEntry>[
      CheatEntry(
        '缩进就是语法',
        '冒号结尾的行（if / for / while / def / class / try），下一行必须缩进；'
            '同一块代码缩进要一致（推荐 4 个空格）。',
        code: 'if score >= 60:\n    print("及格")\nelse:\n    print("不及格")',
      ),
      CheatEntry(
        'f-string 格式化',
        'f"..." 里用 {} 直接嵌变量，冒号后面写格式：.2f 两位小数、>5 右对齐、, 千分位。',
        code: 'pi = 3.14159\nprint(f"pi = {pi:.2f}")   # pi = 3.14\nprint(f"{42:>5}")          #    42',
      ),
      CheatEntry(
        '列表推导',
        '一行造出一个列表：[表达式 for 变量 in 序列 if 条件]。',
        code: 'squares = [x * x for x in range(10)]\nevens = [x for x in range(10) if x % 2 == 0]',
      ),
      CheatEntry(
        '切片',
        'a[起:止] 取一段（不含止），a[::-1] 倒序，a[-1] 最后一个。',
        code: 'a = [1, 2, 3, 4, 5]\nprint(a[1:3])   # [2, 3]\nprint(a[::-1])  # [5, 4, 3, 2, 1]',
      ),
    ],
  ),
  CheatSection(
    '内置函数',
    <CheatEntry>[
      CheatEntry('print', '输出，可以一次给多个，默认用空格隔开。', code: 'print(1, 2, sep="-")  # 1-2'),
      CheatEntry('input', '读一行输入：从控制台底部 stdin 行读，回车发送。', code: 'name = input("你叫什么? ")\nprint("你好, " + name)'),
      CheatEntry('len', '长度：字符串字符数、列表元素个数。', code: 'len("abc")  # 3'),
      CheatEntry('range', '整数序列 range(起, 止, 步长)，常配 for 用。', code: 'list(range(0, 10, 2))  # [0, 2, 4, 6, 8]'),
      CheatEntry('int / float', '转整数 / 转小数；int("12") 把字符串转数字。', code: 'int("12") + 1  # 13'),
      CheatEntry('str', '转字符串。数字拼字符串必须先转。', code: 'str(3) + "个"  # "3个"'),
      CheatEntry('list / dict / set', '造列表 / 字典 / 集合（集合自动去重）。', code: 'set([1, 1, 2])  # {1, 2}'),
      CheatEntry('sum / max / min', '求和 / 最大值 / 最小值，可以直接吃生成器。', code: 'sum(range(101))  # 5050'),
      CheatEntry('sorted', '返回排好序的新列表，reverse=True 倒序，key= 指定比较依据。', code: 'sorted([3, 1, 2], reverse=True)  # [3, 2, 1]'),
      CheatEntry('enumerate', '遍历时同时拿到下标和值。', code: 'for i, ch in enumerate("ab"):\n    print(i, ch)'),
      CheatEntry('zip', '把两个序列对应位置配对。', code: 'list(zip([1, 2], "ab"))  # [(1, "a"), (2, "b")]'),
      CheatEntry('abs / round', '绝对值 / 四舍五入到指定位数。', code: 'round(3.14159, 2)  # 3.14'),
      CheatEntry('type / isinstance', '看类型 / 判断是不是某个类型。', code: 'isinstance(3, int)  # True'),
    ],
  ),
  CheatSection(
    '常用标准库',
    <CheatEntry>[
      CheatEntry('math', 'sqrt 开方、pi、sin/cos、floor/ceil、log。', code: 'import math\nmath.sqrt(16)  # 4.0'),
      CheatEntry('random', 'randint 整数、random 小数、choice 抽一个、shuffle 洗牌。', code: 'import random\nrandom.randint(1, 6)'),
      CheatEntry('statistics', 'mean 平均、median 中位数、pstdev 总体标准差。', code: 'import statistics\nstatistics.mean([1, 2, 3])  # 2'),
      CheatEntry('datetime', '取当前时间、算日期差。', code: 'from datetime import datetime\nprint(datetime.now())'),
      CheatEntry('collections', 'Counter 数频次（比手写字典省事）。', code: 'from collections import Counter\nCounter("apple")["p"]  # 2'),
      CheatEntry('itertools', '组合、排列、无限计数。', code: 'import itertools\nlist(itertools.combinations([1, 2, 3], 2))'),
      CheatEntry('json', 'dumps 变字符串、loads 变回对象。', code: 'import json\njson.dumps({"a": 1})  # \'{"a": 1}\''),
      CheatEntry('re', '正则匹配与替换。', code: 'import re\nre.findall(r"\\d+", "a1b22")  # ["1", "22"]'),
    ],
  ),
  CheatSection(
    '报错怎么办',
    <CheatEntry>[
      CheatEntry('SyntaxError', '语法错：多半是少了冒号、括号/引号没配对，或混进了中文标点。报错行号指的那一行就是。'),
      CheatEntry('IndentationError', '缩进错：某行缩进多了或少了，或者 tab 和空格混用。'),
      CheatEntry('NameError', '名字没定义：变量名拼错，或者用在了赋值之前。'),
      CheatEntry('TypeError', '类型不对：数字和字符串直接相加、函数参数个数不对。用 str()/int() 转一下。'),
      CheatEntry('ValueError', '值不对：int("abc") 这种，内容不是合法数字。'),
      CheatEntry('ZeroDivisionError', '除以 0：先判断除数是不是 0。'),
      CheatEntry('IndexError', '下标越界：列表只有 n 个元素，却访问了 a[n]。'),
      CheatEntry('KeyError', '字典里没有这个键：用 d.get(k, 默认值) 更安全。'),
      CheatEntry('AttributeError', '对象没有这个属性/方法：名字拼错，或类型不是你以为的那个。'),
      CheatEntry('ModuleNotFoundError', '模块不存在：拼写错，或者是装不了的第三方库（如 numpy）。'),
      CheatEntry('RecursionError', '递归太深：递归没有正确的终止条件。'),
      CheatEntry('FileNotFoundError', '文件不存在：路径写错，或文件不在工程目录里。'),
    ],
  ),
];

/// Python 速查页：把上面的内容排版成可滚动的分组卡片。
class PythonCheatsheetPage extends StatelessWidget {
  const PythonCheatsheetPage({super.key, this.sections = pythonCheatSheet});

  final List<CheatSection> sections;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = AppPalette.of(context);
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Python 速查')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: <Widget>[
          Text(
            '平板上没有浏览器可以随时查，这里放的是最常翻的几页。'
            '示例都可以直接复制到编辑器里跑。',
            style: TextStyle(fontSize: 12.5, color: palette.textMuted),
          ),
          const SizedBox(height: 12),
          for (final CheatSection section in sections) ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 6, left: 2),
              child: Text(
                section.title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: scheme.primary,
                ),
              ),
            ),
            Card(
              margin: EdgeInsets.zero,
              child: Column(
                children: <Widget>[
                  if (section.intro != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                      child: Text(
                        section.intro!,
                        style: TextStyle(fontSize: 12, color: palette.textMuted),
                      ),
                    ),
                  for (int i = 0; i < section.entries.length; i++) ...<Widget>[
                    if (i > 0) Divider(height: 1, color: palette.border),
                    _EntryTile(entry: section.entries[i], palette: palette),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry, required this.palette});

  final CheatEntry entry;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            entry.name,
            style: AppTheme.mono(
              fontSize: 13,
              color: palette.code,
            ).copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 3),
          Text(
            entry.summary,
            style: TextStyle(fontSize: 12.5, height: 1.45, color: palette.text),
          ),
          if (entry.code != null) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: palette.panelAlt,
                borderRadius: BorderRadius.circular(6),
              ),
              child: SelectableText(
                entry.code!,
                style: AppTheme.mono(
                  fontSize: 11.5,
                  color: palette.code,
                ).copyWith(height: 1.5),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

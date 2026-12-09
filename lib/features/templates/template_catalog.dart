import '../../data/models/program_language.dart';
import '../../data/models/project.dart';
import '../../data/models/source_file.dart';

/// 内置代码模板。
///
/// 注意：模板内容使用原始字符串（r'''...'''），保证 `\n` 等转义按源码原样写入文件。
class TemplateCatalog {
  TemplateCatalog._();

  /// 某语言的 Hello World 模板。
  static String helloWorld(ProgramLanguage language) {
    switch (language) {
      case ProgramLanguage.c:
        return cHelloWorld;
      case ProgramLanguage.cpp:
        return cppHelloWorld;
      case ProgramLanguage.python:
        return pythonHelloWorld;
    }
  }

  /// 示例工程列表：首次启动时展示，方便直接点开体验。
  ///
  /// 「C 语言入门」排在最前：Phase 3 起 C 是唯一能真编译真运行的语言，
  /// 装好应用第一次点「运行」就应该看到真实结果。
  static List<Project> demoProjects() {
    final DateTime now = DateTime.now();
    return <Project>[
      Project(
        id: 'demo-c',
        name: 'C 语言入门',
        language: ProgramLanguage.c,
        files: <SourceFile>[
          const SourceFile(path: 'main.c', content: cIntegralDemo),
          const SourceFile(path: 'util.h', content: cUtilHeader),
          const SourceFile(path: 'util.c', content: cUtilSource),
          const SourceFile(path: 'hello.c', content: cHelloWorld),
          const SourceFile(path: 'input.c', content: cStdinDemo),
        ],
        createdAt: now.subtract(const Duration(days: 5)),
        updatedAt: now,
      ),
      Project(
        id: 'demo-cpp',
        name: 'C++ 算法练习',
        language: ProgramLanguage.cpp,
        files: <SourceFile>[
          const SourceFile(path: 'main.cpp', content: cppSortDemo),
          const SourceFile(path: 'hello.cpp', content: cppHelloWorld),
        ],
        createdAt: now.subtract(const Duration(days: 3)),
        updatedAt: now.subtract(const Duration(hours: 5)),
      ),
      Project(
        id: 'demo-python',
        name: 'Python 入门',
        language: ProgramLanguage.python,
        files: <SourceFile>[
          const SourceFile(path: 'main.py', content: pythonFibDemo),
          const SourceFile(path: 'hello.py', content: pythonHelloWorld),
          const SourceFile(path: 'input.py', content: pythonInputDemo),
          const SourceFile(path: 'stats.py', content: pythonStatsDemo),
          const SourceFile(path: 'class.py', content: pythonClassDemo),
          const SourceFile(path: 'errors.py', content: pythonErrorDemo),
          const SourceFile(path: 'funcs.py', content: pythonFuncDemo),
          const SourceFile(path: 'util.py', content: pythonUtilModule),
          const SourceFile(path: 'multi.py', content: pythonMultiFileDemo),
        ],
        createdAt: now.subtract(const Duration(days: 1)),
        updatedAt: now.subtract(const Duration(hours: 2)),
      ),
    ];
  }

  static const String cHelloWorld = r'''#include <stdio.h>

int main(void) {
    printf("Hello, CodePad!\n");
    return 0;
}
''';

  /// 真编译示例：梯形法求定积分，被积函数在 util.c 里（演示多文件编译）。
  static const String cIntegralDemo = r'''#include <stdio.h>

#include "util.h"

/* 梯形法计算 f(x) 在 [0, 1] 上的定积分，f(x)=x^2，精确值为 1/3。
   f 定义在同工程的 util.c 里：点「运行」会同时编译 main.c 与 util.c。 */

int main(void) {
    const int n = 1000;
    const double a = 0.0;
    const double b = 1.0;
    const double h = (b - a) / n;

    double sum = (f(a) + f(b)) / 2.0;
    for (int i = 1; i < n; i++) {
        sum += f(a + i * h);
    }

    double integral = sum * h;
    printf("梯形法 n = %d\n", n);
    printf("积分值 = %.8f\n", integral);
    printf("精确值 = %.8f\n", 1.0 / 3.0);
    printf("误差   = %.2e\n", integral - 1.0 / 3.0);
    return 0;
}
''';

  static const String cUtilHeader = r'''#ifndef CODEPAD_UTIL_H
#define CODEPAD_UTIL_H

/* 被积函数：f(x) = x * x。
   头文件里只放声明，实现放在 util.c —— 否则多个 .c 一起编译会重复定义。 */
double f(double x);

#endif
''';

  static const String cUtilSource = r'''#include "util.h"

double f(double x) {
    return x * x;
}
''';

  /// 标准输入示例：运行后在控制台底部 stdin 输入行填数字再回车。
  static const String cStdinDemo = r'''#include <stdio.h>

int main(void) {
    int n;
    printf("请输入一个整数: ");
    fflush(stdout);   /* 管道默认块缓冲，不刷新可能看不到提示 */

    if (scanf("%d", &n) != 1) {
        printf("\n没有读到输入：请在控制台底部的 stdin 输入行填一个整数再回车\n");
        return 1;
    }

    printf("%d 的平方是 %d\n", n, n * n);
    return 0;
}
''';

  static const String cppHelloWorld = r'''#include <iostream>

int main() {
    std::cout << "Hello, CodePad!" << std::endl;
    return 0;
}
''';

  static const String cppSortDemo = r'''#include <algorithm>
#include <iostream>
#include <vector>

int main() {
    std::vector<int> nums = {5, 2, 9, 1, 7, 3};
    std::sort(nums.begin(), nums.end());

    std::cout << "排序结果: ";
    for (int value : nums) {
        std::cout << value << ' ';
    }
    std::cout << std::endl;
    return 0;
}
''';

  static const String pythonHelloWorld = r'''print("Hello, CodePad!")
''';

  static const String pythonFibDemo = r'''def fib(n):
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)


if __name__ == "__main__":
    print("前 10 项斐波那契数列:", [fib(i) for i in range(10)])
''';

  /// 交互示例：运行后控制台底部会出现输入行，敲数字回车即可。
  static const String pythonInputDemo = r'''# 交互示例：运行后在下方的输入行里敲一个整数再回车。
# input() 的提示文字不带换行就会立刻显示，所以能看到 "n = " 在等输入。

n = int(input("n = "))
print(f"{n} 的平方是 {n * n}")

# 一次读多行：每行一个数，空行结束（直接点「停止」也能退出）。
print("再输入几个数，每行一个，空行结束：")
total = 0
count = 0
while True:
    line = input()
    if line.strip() == "":
        break
    total += float(line)
    count += 1

if count:
    print(f"共 {count} 个，和 = {total:g}，平均 = {total / count:g}")
else:
    print("没有输入任何数字")
''';

  /// 不依赖输入的 Python 示例：列表推导、字典统计、f-string 格式化。
  static const String pythonStatsDemo = r'''words = ["apple", "banana", "apple", "cherry", "banana", "apple"]

# 用字典数一数每个单词出现几次
counts = {}
for w in words:
    counts[w] = counts.get(w, 0) + 1

print("单词出现次数：")
for word, times in sorted(counts.items()):
    bar = "█" * times
    print(f"  {word:<8} {times:>2}  {bar}")

# 列表推导 + 内置函数
lengths = [len(w) for w in words]
print(f"\n最长单词长度 = {max(lengths)}，平均长度 = {sum(lengths) / len(lengths):.2f}")
''';

  /// 类与对象示例：银行账户，顺手演示 raise 和 __str__。
  static const String pythonClassDemo = r'''# 类与对象：一个简单的银行账户
class Account:
    def __init__(self, owner, balance=0.0):
        self.owner = owner
        self.balance = balance

    def deposit(self, amount):
        if amount <= 0:
            raise ValueError("存款金额必须大于 0")
        self.balance += amount
        return self.balance

    def withdraw(self, amount):
        if amount > self.balance:
            raise ValueError("余额不足")
        self.balance -= amount
        return self.balance

    def __str__(self):
        return f"{self.owner} 的账户余额：{self.balance:.2f}"


acc = Account("小明", 100.0)
print(acc)
acc.deposit(50)
acc.withdraw(30)
print(acc)

try:
    acc.withdraw(10000)
except ValueError as e:
    print("取款失败：", e)
''';

  /// 异常处理示例：try / except / else / finally 与自己 raise。
  static const String pythonErrorDemo = r'''# 异常处理：try / except / else / finally
def safe_div(a, b):
    try:
        result = a / b
    except ZeroDivisionError:
        print(f"{a} / {b}：除数不能为 0")
        return None
    else:
        print(f"{a} / {b} = {result}")
        return result
    finally:
        print("-- 这一句总会执行")


safe_div(10, 2)
safe_div(1, 0)


def check_age(age):
    if age < 0:
        raise ValueError(f"年龄不能是负数：{age}")
    return "成年" if age >= 18 else "未成年"


for age in (20, 12, -3):
    try:
        print(age, "->", check_age(age))
    except ValueError as e:
        print("参数有问题：", e)
''';

  /// 函数进阶示例：默认参数、关键字参数、*args、**kwargs、生成器、递归。
  static const String pythonFuncDemo = r'''# 函数进阶：默认参数 / 关键字参数 / *args / **kwargs
def greet(name, greeting="你好", *tags, **extra):
    line = f"{greeting}，{name}！"
    if tags:
        line += " 标签：" + "、".join(tags)
    if extra:
        line += " 其他：" + "，".join(f"{k}={v}" for k, v in extra.items())
    return line


print(greet("小明"))
print(greet("小红", "早上好", "同学", "组长", 班级="三班"))


# 生成器：一次只算一个，省内存
def squares(n):
    for i in range(n):
        yield i * i


print("平方：", list(squares(6)))
print("平方和：", sum(squares(6)))


def factorial(n):
    return 1 if n <= 1 else n * factorial(n - 1)


print("10! =", factorial(10))
''';

  /// 可以被别的文件 import 的模块：函数 + 一个 `__main__` 自测。
  static const String pythonUtilModule = r'''# util.py —— 别的文件 import util 就能拿到这些函数


def average(numbers):
    """返回平均值；空列表返回 0.0。"""
    if not numbers:
        return 0.0
    return sum(numbers) / len(numbers)


def grade(score):
    """分数转等级，顺便演示多分支。"""
    if score >= 90:
        return "A"
    elif score >= 80:
        return "B"
    elif score >= 60:
        return "C"
    return "D"


def bar(value, width=20):
    """用方块画条形，方便在控制台里看比例。"""
    filled = int(round(value / 100 * width))
    return "█" * filled + "·" * (width - filled)


# 只有「直接运行这个文件」时才执行；被 import 时不会打扰别人。
if __name__ == "__main__":
    print("util 自测：", average([1, 2, 3]), grade(85))
''';

  /// 一个工程两个文件：multi.py 用 util.py 里的函数。
  static const String pythonMultiFileDemo = r'''# multi.py —— 同一个工程里的另一个文件
# 左边文件树里的 util.py 直接 import 就行，不用装、不用改 sys.path

import util                      # 整个模块
from util import average, grade  # 只要两个函数
import util as u                 # 起个别名

scores = [92, 78, 65, 88, 50]

print("平均分：", average(scores))
print("等级：", grade(average(scores)))

for score in scores:
    print(f"{score:>3} 分  {u.bar(score)}")

print("最高分：", max(scores), "最低分：", min(scores))
''';


  /// 高数用得上的示例工程（可以在首页一键加入，不必手打代码）。
  static List<Project> calculusProjects() {
    final DateTime now = DateTime.now();
    return <Project>[
      Project(
        id: 'demo-c-quadrature',
        name: '数值积分：梯形 vs 辛普森',
        language: ProgramLanguage.c,
        files: <SourceFile>[
          const SourceFile(path: 'quadrature.c', content: cQuadratureDemo),
        ],
        createdAt: now,
        updatedAt: now,
      ),
      Project(
        id: 'demo-c-taylor',
        name: '泰勒展开与余项',
        language: ProgramLanguage.c,
        files: <SourceFile>[
          const SourceFile(path: 'taylor.c', content: cTaylorDemo),
        ],
        createdAt: now,
        updatedAt: now,
      ),
    ];
  }

  /// 复合梯形 / 复合辛普森算 ∫₀^π sin x dx，并打印误差随 n 的变化。
  static const String cQuadratureDemo = r'''#include <stdio.h>
#include <math.h>

/* 被积函数 f(x) = sin(x)，积分区间 [0, pi] */
static double f(double x) { return sin(x); }

/* 复合梯形公式 */
static double trapezoid(double a, double b, int n) {
    double h = (b - a) / n;
    double sum = (f(a) + f(b)) / 2.0;
    for (int i = 1; i < n; i++) {
        sum += f(a + i * h);
    }
    return sum * h;
}

/* 复合辛普森公式（n 必须为偶数） */
static double simpson(double a, double b, int n) {
    double h = (b - a) / n;
    double sum = f(a) + f(b);
    for (int i = 1; i < n; i++) {
        sum += (i % 2 == 1 ? 4.0 : 2.0) * f(a + i * h);
    }
    return sum * h / 3.0;
}

int main(void) {
    const double pi = 3.14159265358979323846;
    const double exact = 2.0; /* ∫₀^π sin x dx = 2 */

    printf("%4s %14s %12s %14s %12s\n", "n", "trapezoid", "err", "simpson", "err");
    for (int n = 10; n <= 320; n *= 2) {
        double t = trapezoid(0.0, pi, n);
        double s = simpson(0.0, pi, n);
        printf("%4d %14.8f %12.2e %14.8f %12.2e\n",
               n, t, fabs(t - exact), s, fabs(s - exact));
    }
    return 0;
}
''';

  /// e^x 的麦克劳林展开：实际误差 vs 拉格朗日余项上界。
  static const String cTaylorDemo = r'''#include <stdio.h>
#include <math.h>

/* e^x 的麦克劳林展开：1 + x + x^2/2! + ... + x^n/n! */
static double taylor_exp(double x, int n) {
    double term = 1.0;
    double sum = 1.0;
    for (int k = 1; k <= n; k++) {
        term *= x / k;
        sum += term;
    }
    return sum;
}

static double fact(int n) {
    double r = 1.0;
    for (int i = 2; i <= n; i++) {
        r *= i;
    }
    return r;
}

int main(void) {
    const double x = 1.0;
    const double exact = exp(x);

    printf("e^%.1f = %.10f\n\n", x, exact);
    printf("%3s %18s %12s %12s\n", "n", "taylor", "err", "bound");

    for (int n = 1; n <= 12; n++) {
        double t = taylor_exp(x, n);
        /* 拉格朗日余项：R_n = e^xi * x^(n+1) / (n+1)!，0 < xi < 1，故 e^xi < 3 */
        double bound = 3.0 / fact(n + 1);
        printf("%3d %18.10f %12.3e %12.3e\n", n, t, fabs(t - exact), bound);
    }
    return 0;
}
''';
}

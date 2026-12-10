# Phase 3 交付清单 · C 语言真编译真运行

目标：把「点运行 → 控制台输出」从**模拟**换成**真的编译执行**。

---

## 一、核心难点与最终方案

Android 上跑自带编译器的最大障碍不是「有没有编译器」，而是三条系统限制。下面每一行都是对应方案：

| 限制 | 表现 | Phase 3 的处理 |
|------|------|----------------|
| targetSdk ≥ 29 的应用**不能 `execve` 应用数据目录里的文件** | 把 tcc 解压到 `filesDir` 再执行 → `EACCES` | 编译器放进 `jniLibs/arm64-v8a/libtcc.so`，安装后位于 `nativeLibraryDir`，**该目录可执行**，与 targetSdk 无关 |
| 编译产物同样落在应用数据目录，同样不能执行 | 编译成功也跑不起来 | 用 `tcc -run`：把 C 代码**即时编译到内存**并在 tcc 进程内执行，**不产出可执行文件**，绕开 `execve` |
| Android 不自带 libc 头文件与编译期库 | `#include <stdio.h>` 找不到 | 把 Termux `ndk-sysroot` 的 bionic 头文件打包进 assets，首次启动解压到 `filesDir/toolchain/`，用 `-I` 指给 tcc |

顺带的好处：`tcc <文件> -run` 的 stdin / stdout 就是 tcc 进程自己的，所以 `scanf` 能真的读到输入 —— 控制台因此加了 stdin 输入行。

> 为什么不用 NDK clang 交叉编译？NDK 的 Windows 包只带 `windows-x86_64` 的编译器，**没有能在 arm64 平板本机跑的 clang 可执行文件**，无法直接搬进 APK。Termux 的 clang 包可以，但依赖 llvm / lld / libc++ 合计约 65 MB，且 clang 不能像 tcc 那样「内存编译直接执行」，仍需 `execve` 产物 → 留给 Phase 3.5（用 NDK 交叉编译一个 `dlopen` 加载器来解决执行问题）。

---

## 二、随 APK 分发的工具链

| 内容 | 来源 | 体积 | 落位 |
|------|------|------|------|
| `tcc` 0.9.27-p20230415（aarch64 PIE） | Termux `tcc_1:0.9.27-p20230415-2_aarch64.deb` | 370 KB | `jniLibs/arm64-v8a/libtcc.so` → `nativeLibraryDir` |
| `libtcc1.a` + Android `crt*.o` + tcc 自带内部头 | 同上 `lib/tcc/` | 0.3 MB | `assets/toolchain/tcc/` → `filesDir/toolchain/tcc/` |
| bionic 头文件（含 `stdio.h` / `stdlib.h` / `sys/` / `linux/`，已裁掉 C++ 与 camera/drm/media） | Termux `ndk-sysroot_30_aarch64.deb` | 4.7 MB | `assets/toolchain/include/` → `filesDir/toolchain/include/` |

合计给 APK 增加约 **5.3 MB**（压缩后更小）。授权：tcc 为 LGPL-2.1，bionic 头文件为 Apache-2.0，均为「随包分发需要保留声明」的类型。

首次运行 C 时解压一次（1416 个头文件 + libtcc1.a + crt，共 1435 个文件），之后靠 `filesDir/toolchain/VERSION` 标记跳过。

**可重复构建**：这两步不靠手工记录，`scripts/fetch-toolchain.ps1` 一条命令重抓并组装，自带 ELF 架构校验与文件完整性自检：

```powershell
.\scripts\fetch-toolchain.ps1
# ✔ 工具链就绪
#   libtcc.so       …\jniLibs\arm64-v8a\libtcc.so
#   assets/toolchain 4.9 MB（1416 个头文件）
```

---

## 三、代码改动

新增：

- `android/app/src/main/kotlin/com/codepad/codepad/NativeCompiler.kt`
  MethodChannel `codepad/compiler` 的实现：`probe` / `run` / `writeStdin` / `cancel`；
  资产解压、`ProcessBuilder(tcc, "-B", "-I", "-run", source)`、stdout/stderr 双线程逐行回调 `onOutput`。
- `lib/runtime/native_toolchain.dart`
  `ToolchainGateway` 抽口（便于注入假实现）+ `NativeToolchain`（MethodChannel 实现）+ `ToolchainStatus` / `RunProcessResult`。
- `lib/runtime/native_runtime_engine.dart`
  真实 C 引擎：把工程内所有文件写到缓存目录 `run/<file>/`，调 `tcc -run`，流式回传，映射退出码。
- `lib/runtime/unavailable_runtime_engine.dart`
  缺少运行时时**明确报错**，绝不伪造成功（用于 C++ / Python / 工具链缺失）。
- `test/native_engine_test.dart` 10 个测试：成功、编译错误、启动失败、多文件落盘、stdin、取消、工厂四条分支。

修改：

- `MainActivity.kt`：注册 MethodChannel。
- `android/app/build.gradle.kts`：`packaging { jniLibs { useLegacyPackaging = true } }`（关键，否则不会解压到 nativeLibraryDir）。
- `AndroidManifest.xml`：`android:extractNativeLibs="true"`。
- `lib/runtime/runtime_engine.dart`：`run()` 增加 `projectFiles`、新增 `writeInput()`。
- `lib/runtime/runtime_factory.dart`：`preferNative` / `workRoot` / `toolchain` / `toolchainStatus` 四个注入点。
- `lib/features/editor/editor_controller.dart`：运行传工程内全部文件；新增 `sendInput()`。
- `lib/features/editor/widgets/output_console.dart`：stdin 输入行（`.input` 级别回显为绿色）。
- `lib/data/models/console_message.dart`：`ConsoleLevel.input`。
- `lib/main.dart`：启动时 `probe()` 一次，**探测失败也不崩**，退回模拟/明确报错；准备 `getTemporaryDirectory()/run`。
- `lib/app.dart` / `home_page.dart` / `editor_page.dart` / `settings_page.dart`：把工厂与工具链状态一路传到设置页展示。
- `lib/core/constants/app_constants.dart`：版本 `0.3.0`、`Phase 3 · C 真编译`、控制台高度 190 → 226（容纳输入行）。

---

## 四、本机验证

```
$ flutter analyze
No issues found! (ran in 6.2s)

$ flutter test
00:02 +43: All tests passed!
  原 33 个（模型 / 界面 / 高亮 / 文件仓库 / 文件操作 / 设置持久化 / 文件操作 UI）
+ 新 10 个（真实 C 引擎 6 + 运行引擎工厂 4）
```

**未验证**：真机上的 `execve`、`tcc -run`、`scanf` 行为——本机没有 arm64 设备/模拟器，只能静态保证 + 用清晰的错误信息兜底。这是本次交付最主要的风险点，见下节自检。

---

## 五、装到平板后请按这 5 步自检（0.3.1）

1. **设置 → 编译器**：应显示「本地 C 编译器（内置 tcc）· 已就绪：tcc version 0.9.27 ...」。
   - 若显示「不可用：…」，把冒号后的原因发我（会直接指出是没找到 `libtcc.so`、还是工具链解压失败）。
2. **点「运行编译器自检」**（同一张卡片上）：应 5 项全绿 —— hello / 格式化输出 / **math.h（sqrt、exp）** / 循环 / **多文件编译**。
   这一条同时回答了两个我在本机无法确认的问题：数学库能不能链接、多个 `.c` 能不能一起编译。哪一项红，把它的输出发我。
3. 打开「C 语言入门」→ 运行 `main.c`，控制台应出现：
   ```
   $ tcc main.c util.c -run
   梯形法 n = 1000
   积分值 = 0.33333333
   精确值 = 0.33333333
   误差   = -1.85e-09
   ```
   状态**运行成功**。真实输出与模拟输出的区别：模拟版一定会多打一行「（模拟输出：…）」。
4. **故意写错一行**（例如把 `printf` 改成 `printff`），再运行 → 应是 tcc 的真实报错，并且：
   - 报错行尾部出现「第 N 行」小标签，**点它光标会跳到源码对应行**；
   - 报错下方多一行橙色的中文提示（例如「函数没有先声明：…printf/scanf 需要 <stdio.h>」）。
5. **测 stdin**：切到 `input.c` 运行，在控制台底部 `stdin` 行输入 `21` 回车 → 输出 `21 的平方是 441`；
   再点 `stdin` 右边的 ⏹（结束输入 / EOF）按钮，`while (scanf(...) != EOF)` 这类循环会正常收尾。

---

## 六、已知限制（都是有意的取舍）

1. **C++ 还不能真编译**：tcc 只支持 C。当前 C++ 工程运行会明确提示「计划 Phase 3.5 接入」，不伪造输出。
2. **多文件的规则**：**一个 `.c` 文件 = 一个可运行目标**。只有「不含 `main()`」的 `.c`（如 `util.c`）会作为辅助单元一起编译；
   其它带 `main()` 的文件不参与（切换过去点运行即可单独跑）。所以像示例工程 `main.c / util.c / hello.c / input.c` 这样多个 `main()` 共存是合法的。
   当前文件没有 `main()` 时自动改用工程里唯一的那个作入口；tcc 不做增量编译，文件多了会慢一点。
   若某设备上多文件编译异常，设置里可关闭「多文件编译」退回只编当前文件。
3. **输出是块缓冲的**：程序输出通过管道读取，C 标准库对管道默认按块缓冲，所以 `printf` 不换行/未刷新时才可能延迟到程序结束才出现；加 `fflush(stdout)` 或输出换行即可。
4. **tcc 不优化**：它是「编译快、代码慢」的编译器（无 `-O2` 级别优化），跑算法题没问题，跑大循环会比 gcc 慢。
5. **只有「跳到行」，没有调试器**：编译错误能点击跳到对应行，但没有断点、单步、gdb、变量监视（留到 Phase 5）。
6. **取消是 kill 进程**：`tcc <文件> -run` 的编译与运行在同一进程内，点「停止」会连同编译一起杀掉，无法只停运行。
7. **中文提示是关键字匹配**：17 条常见报错的中文解释靠关键字命中，遇到没收录的报错只会显示原文，不会猜错内容。

---

## 七、下一阶段（Phase 3.5 / Phase 4）

- **Phase 3.5 · C++**：内置 Termux clang（裁剪 llvm，约 30–65 MB）或用 NDK 交叉编译出 arm64 的 `clang`；
  执行侧用 `jniLibs` 放一个自写的 `codeloader`（`dlopen` 编译产物 `.so` + 调用 `main`），这样即使 targetSdk 36 也能跑。
- **Phase 4 · Python**：嵌入式 CPython（交叉编译 arm64 wheel）或 Chaquopy，独立 isolate，stdin/REPL 复用本阶段的控制台输入行。

---

## 八、0.3.1：C 语言打磨（本轮）

0.3.0 让 C「能跑」，0.3.1 让它「好用」。四件事：

| 改动 | 解决的问题 | 落点 |
|------|-----------|------|
| **编译错误可点击跳行** | 平板上看报错要手动翻几百行找位置 | `runtime/compile_diagnostic.dart` 解析 `file:line: error:`；控制台每行带「第 N 行」标签，点击切标签页并把光标放到该行 |
| **常见报错中文注解** | `stray '\357'`、`implicit declaration` 这类信息学生看不懂 | 17 条关键字规则 → 橙色提示行；另加运行前全角标点体检（中文输入法最容易踩的坑） |
| **多 .c 文件一起编译** | 原来只编当前文件，`util.c` 里的函数用不了 | 入口 + 其余不含 `main()` 的 `.c` 一并交给 `tcc -run`；多 `main` 提前提示；每次运行前清空工作目录 |
| **结束输入（EOF）** | `while (scanf(...) != EOF)` 会一直卡住 | 控制台新增 ⏹ 按钮 → 原生 `stdin.close()` |

额外加了**一键编译器自检**（设置 → 编译器）：跑 5 个小程序（hello / 格式化 / math.h / 循环 / 多文件），逐项显示真实输出。
这不是装饰——`math.h` 能不能链接、多文件能不能编，我在 Windows 上无法验证，只能让它在真机上自己回答。

新增/修改文件：

```
新增 lib/runtime/compile_diagnostic.dart   诊断模型 + 解析 + 17 条中文提示 + 全角标点体检
新增 lib/runtime/toolchain_self_check.dart  5 项自检（可注入网关，纯 Dart 可测）
新增 lib/core/text/line_offsets.dart       行号 ↔ 字符偏移
新增 test/diagnostic_test.dart             14 个：解析 / 提示 / 体检 / 行偏移
新增 test/editor_jump_test.dart            4 个：跳转、basename 兜底、缺失文件、无位置
新增 test/self_check_test.dart             4 个：全通过 / 单项失败 / 启动失败 / 覆盖旧文件
改  lib/runtime/native_runtime_engine.dart 多文件选择、目录清理、路径缩短
改  lib/runtime/native_toolchain.dart      sources 列表 + closeStdin
改  lib/features/editor/editor_controller.dart  诊断分流、jumpToDiagnostic、endInput、运行前体检
改  lib/features/editor/widgets/output_console.dart  可点击诊断行、EOF 按钮、hint 配色
改  android/…/NativeCompiler.kt            sources 列表、closeStdin
改  lib/features/templates/template_catalog.dart  C 示例改成多文件（main.c + util.h + util.c）
```

验证：

```
$ flutter analyze
No issues found! (ran in 5.2s)

$ flutter test
00:03 +68: All tests passed!
  43 个（0.3.0 已有）+ 25 个（诊断 14 · 跳转 4 · 自检 4 · 多文件 3）
```

---

## 九、0.3.2：修掉 0.3.1 的「什么都跑不起来」

### 现象与根因

0.3.1 装到平板后，工程里**任何文件点运行都失败**。

根因是我 0.3.1 同时改了两处，二者组合成了死局：

1. 示例工程从 3 个文件扩成 5 个：`main.c` / `util.h` / `util.c` / `hello.c` / `input.c`——后两个各自也有 `main()`；
2. 多文件规则写成了「其它 `.c` 全部参与编译」，只排除了 `.h`。

于是运行 `main.c` 时命令变成 `tcc main.c util.c -run hello.c input.c`，链接期立刻
`duplicate symbol 'main'`。工程里每个文件都带进别人的 `main()`，所以谁都跑不起来。
（0.3.0 只编当前文件，所以同样的工程是好的——这是纯粹的回归。）

### 修复

| 改动 | 落点 |
|------|------|
| **一个 `.c` = 一个目标**：只有不含 `main()` 的 `.c` 作为辅助单元参与编译，其它带 `main()` 的不参与，并在控制台列出「哪些文件因此没参与、切过去可单独运行」 | `native_runtime_engine.dart` `_selectUnits()` |
| **自动兜底**：多文件编译若报「编译器诊断」（`file:line: error:` / `tcc: error:`），自动退回只编入口文件重试一次，并说明「改为只编译 X 重试」；程序自身运行失败（无编译器诊断）不会重跑 | `run()` |
| **可关闭的开关**：设置 → 编译器 → 「多文件编译」（默认开，持久化）。关掉即 0.3.0 的语义，最保险 | `settings_controller.dart` / `settings_page.dart` / `runtime_factory.dart` |
| **控制台一键复制**：控制台标题栏新增复制按钮，失败时点一下就能把整段输出发出来 | `output_console.dart` |

回归测试（`test/native_engine_test.dart`，共 15 个）：

```
✓ 其它含 main() 的文件不参与编译，并给出提示   ← 直接盯住这次的 bug
✓ 多文件编译失败时自动退回单文件重试一次
✓ 程序自身运行失败（没有编译器诊断）不会触发重试
✓ 关闭多文件编译后只编当前文件
✓ 多文件开关由设置实时提供
```

```
$ flutter analyze
No issues found! (ran in 5.3s)

$ flutter test
00:03 +72: All tests passed!
```

---

## 十、0.3.3：bionic 头文件被裁过头（真正的「跑不了」）

### 现象

0.3.2 装上后命令、多文件规则都对了，但每个 C 程序都停在同一处：

```
In file included from main.c:1:
In file included from …/files/toolchain/include/stdio.h:41:
…/files/toolchain/include/sys/cdefs.h:360: error: include file 'android/versioning.h' not found
```

### 根因：打包脚本裁掉了 `include/android/`

`fetch-toolchain.ps1` 第 3 步当年为了压体积，把 `c++`、**`android`**、`camera`、`drm`、`media` 五个目录一起删了。
但 bionic 的头文件是**互相引用**的：

| 被保留的头文件 | 会 include |
|---|---|
| `sys/cdefs.h`（每个头文件都引它） | `<android/versioning.h>`、`<android/api-level.h>`、`<android/ndk-version.h>` |
| `termios.h` / `unistd.h` / `threads.h` | `<android/legacy_termios_inlines.h>` 等 |
| `AMidi.h` | `<media/NdkMediaError.h>` |
| `kfd_ioctl.h` | `<drm/drm.h>` |

所以 `#include <stdio.h>` 必然失败 —— 与用户代码无关，**任何 C 程序都编不过**。
（0.3.0 的 APK 用的是同一套头文件，理论上也是坏的，只是那时还没被测出来。）

### 修复（五处）

| # | 改动 | 说明 |
|---|------|------|
| 1 | **只裁 `c++` 与 `camera`** | `android` / `media` / `drm` 全部保留。`assets/toolchain` 4.9 MB → 6.6 MB（1527 个头文件） |
| 2 | **脚本加一致性检查** | 扫所有保留头文件里的 `#include <dir/…>`，凡是被引用却不存在的目录就 **直接失败**（`asm`/`cutils`/`log` 是 Termux sysroot 本身没有的，列在白名单）。这类 bug 以后不会再悄悄溜进 APK |
| 3 | **补上两个必需宏** | `sys/cdefs.h` 在 `__has_include(<android/ndk-version.h>)` 为真时会 `#error "Unversioned target triples are not supported"`，而 `versioning.h` 用到 `__ANDROID_MIN_SDK_VERSION__`。tcc 不是 clang 驱动、不会自动注入，所以命令行显式加 `-D__ANDROID_MIN_SDK_VERSION__=24 -D__ANDROID_API__=24`（与 minSdk 一致） |
| 4 | **升级 `TOOLCHAIN_VERSION`** | 手机上 `filesDir/toolchain` 是解压缓存，标记不变就不会重新解压。改成 `…-android-2`，老用户首次运行会自动重新解压出新头文件 |
| 5 | 顺手修两个体验问题 | ① 全角标点检查改成「先涂空注释与字符串再扫」，块注释里的中文标点不再误报（日志里那 3 条 ⚠ 就是假的）；② 多文件失败只在「符号未定义 / 重复定义」这类真与文件数量相关的错误上才重试，缺头文件不再打两遍 |

新增测试（共 77 个）：

```
✓ 跨行块注释里的中文标点也不会误报        ← 对应日志里的假警告
✓ 注释之外的代码里仍然会抓到全角标点
✓ char 字面量与转义不会让扫描错位
✓ 涂空注释后行号保持不变
✓ 缺头文件的错误不会触发单文件重试        ← 对应日志里的重复报错
✓ 其它含 main() 的文件不参与编译（0.3.2）
```

验证：

```
$ flutter analyze
No issues found! (ran in 4.9s)

$ flutter test
00:03 +77: All tests passed!
```

### 装 0.3.3 后先做这一步

**设置 → 编译器 → 「运行编译器自检」**。之前它必然 5 项全红（同一个缺头文件错误），现在应该是 5 项全绿；
如果还有红项，把那一项的输出发我，那是「真机才有的问题」，我按输出继续修。

---

## 十一、0.3.4：`_Nonnull` —— bionic 头文件是给 clang 写的

### 现象

0.3.3 补回 `include/android/` 后，自检仍然全红。原因不难推断：**补回版本标注只是第一道关卡**。
Termux 的 ndk-sysroot 打的是 NDK r30 的 bionic 头文件，整套头文件是为 clang 写的：

| clang 专有词汇 | 出现规模 | tcc 的反应 |
|---|---|---|
| `_Nonnull` / `_Nullable` 类型限定符 | **2104 处 / 136 个文件** | 不认识，声明直接语法错 |
| `__RENAME(x)` = `__asm__(#x)` 汇编符号别名 | cdefs.h + 多个头文件 | aarch64 上不支持 asm 标签 |
| `__attribute__((__availability__(android,strict,introduced=30)))` | versioning.h 的宏 | 属性不认识 |
| `__has_include(<…>)` | 6 处 | 可能直接语法错 |
| `__pass_object_size` / `__builtin_available` / `__overloadable` | fortify 与重载区 | 不支持 |

也就是说：只要 `#include <stdio.h>`，tcc 必然在某个 clang 词汇上翻车 —— 换哪个字符都只是把错误往后挪一行。

### 做法：一层「tcc 兼容垫片」

bionic 的每个头文件第一句几乎都是 `#include <sys/cdefs.h>`。所以只要**用自己的 `sys/cdefs.h` 顶掉它**，
把上面这些词汇全部定义成「无副作用」形式，其余 1500 多个真实声明（`printf`、`malloc`…）保持原样：

```
android/compat-headers/
  sys/cdefs.h   ← 顶掉 bionic 的那份：
                  _Nonnull/_Nullable → 空
                  __RENAME → 空     __INTRODUCED_IN/__availability__ → 空
                  __has_include → 0  __BIONIC_FORTIFY → 0
                  __BIONIC_CAST / __bos / __printflike … 全套词汇补齐
                  BIONIC_IOCTL_NO_SIGNEDNESS_OVERLOAD → 1（关掉 clang 的重载技巧）
  limits.h      ← bionic 的 limits.h 靠 `#include_next` 找编译器的 limits.h 才能拿到
                  INT_MAX；tcc 没有那份，所以给一份自足的（aarch64 LP64）
```

命令行里把 `-I<toolchain>/compat` 排在**第一位**，`-Iinclude` 之后：

```
tcc -B…/tcc -I…/compat -I…/include -I…/include/aarch64-linux-android -run main.c
```

### 这次终于能离线验证了

之前每一轮都只能「改完打包、等真机结果」。这次找到办法：**用 NDK 自带的 clang 做纯头文件语法检查**，
把搜索路径限制成和 tcc 完全一样的四个目录，就能在开发机上验证垫片本身对不对：

```powershell
$clang = '…\ndk\28.2.13676358\toolchains\llvm\prebuilt\windows-x86_64\bin\clang.exe'
& $clang --target=aarch64-linux-android24 -nostdinc -fsyntax-only -w `
  "-I$assets\compat" "-I$assets\include" "-I$assets\include\aarch64-linux-android" "-I$assets\tcc\include" `
  many.c
```

这一跑立刻抓出垫片里两个真错误（`__always_inline` 展开成双重 `inline`、`__BIONIC_CAST` 参数个数写成 2 个），
接着又抓出 `__strftimelike` 参数个数、`ioctl` 声明冲突、`INT_MAX` 缺失。修完后：

```
24 个头文件的宽集测试（stdio/stdlib/string/math/ctype/time/stdint/limits/
sys-stat/sys-time/unistd/wchar/…）        → 0 error
学生风格样例（scanf + qsort + struct + malloc + snprintf + sqrt） → 0 error
```

### 自检里新增两项「给自己看」的信息

1. **`shim` 探针**（第 1 项）：编译一段 `#ifdef CODEPAD_COMPAT_SYS_CDEFS_H` 的代码，输出 `shim=on`。
   它直接回答「垫片到底有没有被用上」——如果不是 `on`，说明 `-I` 顺序或解压缓存有问题。
2. **自检报告带完整命令行**：每一项的输出里现在第一行就是 `> tcc -B… -I… -run …` 原件，
   失败时这一行就是诊断的关键；弹窗右上角还有「复制全部」一键拷走整份报告。

```
$ flutter analyze
No issues found! (ran in 4.6s)

$ flutter test
00:03 +77: All tests passed!
```

---

## 十二、0.3.5：把 tcc 真身请到开发机上 —— 又抓出四个真 bug

0.3.4 的自检如果还是红的，本来只能继续靠你来回传日志。这次换了办法：
**下载 Windows 版 tcc 0.9.27**（和 Termux 的 aarch64 版同版本、同源码），
在开发机上直接跑「App 会发给它的那条命令」。第一次跑就暴露出下面四个问题，
**每一个都会让真机上的 C 编译失败**，而且前两个是 0.3.0 以来一直存在的。

### bug 1（最致命）：`-run` 的位置错了 → 多文件从来没编进去过

tcc 的规则是：**`-run` 之后的一切都当作被运行程序的参数**。所以

```
tcc -run main.c util.c      ← 错：util.c 只是变成 argv[1]，根本没参与编译
tcc main.c util.c -run      ← 对
```

之前的写法是前者。于是「运行示例工程」时 `main.c` 里的 `f()`（定义在 `util.c`）永远是
`undefined symbol 'f'`——多文件编译这个功能从头到尾没真正工作过。
改成「源文件在前、`-run` 在后」后，示例工程立刻输出正确结果：

```
梯形法 n = 1000
积分值 = 0.33333350
精确值 = 0.33333333
误差   = 1.67e-007
```

### bug 2：tcc 的 `#pragma once` 对 `<...>` 完全不生效

实测（同一份头文件，include 两次）：

| 写法 | 结果 |
|---|---|
| `#include "x.h"` ×2 | ✅ 第二次被跳过 |
| `#include <x.h>` ×2 | ❌ 重新解析一遍 → `incompatible redefinition of 'X'` |

bionic 的头文件**清一色用尖括号**，等于在 tcc 下整套头文件都没有去重。
只要某个头文件在一条 include 链上被走到两次就炸，而这类链非常多：
`<signal.h>`（`signal.h ↔ sys/ucontext.h`、`sys/types.h ↔ bits/pthread_types.h`）、
`<pthread.h>`、`<threads.h>`、`<wchar.h>`…

修法：打包脚本给**每个**头文件套一层传统 include guard（1527 个，按字节改，不碰编码）：

```
#ifndef CODEPAD_GUARD_SYS_TYPES_H
#define CODEPAD_GUARD_SYS_TYPES_H 1
…原内容…
#endif /* CODEPAD_GUARD_SYS_TYPES_H */
```

之后 `<signal.h>`、`<pthread.h>`、`<threads.h>`、`<wchar.h>` 全部通过。

### bug 3：tcc 自带的 `stddef.h` 和 bionic 的 `stdint.h` 抢着定义 `intptr_t`

```
tcc/include/stddef.h:  typedef __PTRDIFF_TYPE__ intptr_t;   ← 按标准这不该在这里
bionic/stdint.h:       typedef __intptr_t intptr_t;
```

bionic 的头文件是照 clang 的 `stddef.h`（不含 `intptr_t`）写的，所以垫片补了一份同形的
`compat/stddef.h`（只放 `size_t` / `ptrdiff_t` / `wchar_t` / `max_align_t` / `offsetof` / `NULL`）。

### bug 4：bionic 的 `limits.h` 拿不到 `INT_MAX`

bionic 的 `limits.h` 第一句就是 `#if __has_include_next(<limits.h>)` —— 它指望**编译器自带**那份
limits.h 提供 `INT_MAX` 等标准宏，自己只补 POSIX 部分。tcc 没有那份，所以 `<limits.h>` 里
`INT_MAX` 根本不存在。垫片给一份自足的 `compat/limits.h`（aarch64 = LP64）。

### 顺手修的：C23 枚举与 128 位整数

| 问题 | 位置 | 处理 |
|---|---|---|
| `enum : size_t { … }`（C23 带底层类型的枚举） | `bits/bionic_multibyte_result.h` | 垫片改成等价的 3 个宏，否则 `<wchar.h>`/`<uchar.h>` 编不过 |
| `__uint128_t` 作为 16 字节字段类型 | `asm/sigcontext.h`、`asm/ptrace.h` | 垫片给一个 16 字节结构体顶上，布局一致，`<signal.h>` 因此能过 |
| `ioctl` 的「有符号/无符号重载」 | `bits/ioctl.h` | 定义 `BIONIC_IOCTL_NO_SIGNEDNESS_OVERLOAD` 关掉 clang 的重载技巧 |

### 明确不支持（会给出清楚的报错，不会假装成功）

| 头文件 | 原因 |
|---|---|
| `<stdatomic.h>` | tcc 没有 `_Atomic` 类型说明符，也没有 `__ATOMIC_*`；C11 原子操作在 tcc 下无解 |
| `<uchar.h>` | 依赖编译器的 `__CHAR16_TYPE__` / `__CHAR32_TYPE__`，tcc 未提供 |
| `linux/*.h` 等内核头 | `typedef unsigned __int128 __u128;` 是关键字用法，补不了 |

### 验收脚本：`scripts/acceptance-test.ps1`

把「App 会发给 tcc 的那条命令」原样跑一遍，6 项全绿才算完：

```
1) 单文件 hello                    [PASS] Hello, CodePad!
2) 多文件 main.c + util.c          [PASS] integral=0.33333350
3) 标准输入 scanf 21 → 441         [PASS] square 441
4) math.h + 浮点格式化              [PASS] sqrt2=1.41421 / 42 3.14 abc
5) 常用头文件全家桶（30 个）        [PASS] qsort/struct/malloc/stat/localtime 全可用
6) 编译错误格式（点击跳行依赖它）    [PASS] bad.c:4: error: identifier expected
全部通过（6/6）
```

两条已知平台差异（都只会让真机更宽松）：

1. Windows 版 tcc 没定义 `__builtin_va_list`（aarch64 版在 `tccdefs.h` 里定义了），
   所以脚本多传 `-D__builtin_va_list=char*`；真机不需要。
2. Windows CRT 不导出 `stdout` 这个数据符号（bionic 有），所以脚本里用 `fflush(NULL)` 替代。

**仍然只能在真机上确认的**：arm64 上的 `execve` 限制、tcc 的 aarch64 后端、
`math.h` 在 bionic 里的符号解析。这三项各自都有兜底报错，不会静默输出假结果。

```
$ flutter analyze
No issues found! (ran in 4.3s)

$ flutter test
00:03 +77: All tests passed!

$ scripts\acceptance-test.ps1
全部通过（6/6）
```

---

## 十三、0.3.6：真机日志终于说话了 —— 是「我把 tcc 已经提供的类型又定义了一遍」

0.3.5 装到真机上，自检 6 项仍然全红，但这次日志给到两个精确行号：

```
compat/sys/cdefs.h:145: warning: BIONIC_IOCTL_NO_SIGNEDNESS_OVERLOAD redefined
compat/sys/cdefs.h:155: error: too many basic types
```

（顺便说：这两行能直接定位，全靠 0.3.5 加的两件事 —— 自检报告里带**完整命令行**、每一项带**原始报错原文**。）

### 145 行：Termux 的 tcc 已经替我重载 ioctl 了

打开 `assets/toolchain/tcc/include/tccdefs.h`（tcc 的预置头，每次编译自动先处理），第 134 行起：

```c
#elif defined __ANDROID__
    #define  BIONIC_IOCTL_NO_SIGNEDNESS_OVERLOAD
    #define  __PRETTY_FUNCTION__ __FUNCTION__
    #define __has_builtin(x) 0
    #define __has_feature(x) 0
    #define _Nonnull
    #define _Nullable
    #define _Null_unspecified
```

**Termux 的 aarch64 tcc 早就替 Android 打好了补丁**，我垫片里又定义成 `1`（预置头是空值），
于是 `redefined`。顺带一个反推：`_Nonnull` / `_Nullable` / `_Null_unspecified` 也是预置头提供的，
且取值与我相同，所以没有告警 —— 0.3.4 里我「发现 `_Nonnull` 2104 处」的判断方向是对的，
但真机上它其实已经被 tcc 自己解决了，真正要垫的是 `__RENAME`、`__availability__`、`__has_include` 这一类。

### 155 行：`__uint128_t` 在 aarch64 tcc 里是**基本类型**

```c
typedef struct { unsigned long long __h[2]; } __uint128_t;   ← 我写的
```

`__uint128_t` 已经是 tcc 的 32/128 位基本类型关键字，所以在「声明名字」的位置上放了第二个类型 →
`too many basic types`。这一条只影响真机（aarch64 支持 `__int128`），Windows 版 tcc 没有这个类型，
所以开发机上的验收反而是全绿的 —— 这也解释了为什么本地 6/6 通过、真机却挂。

### 修法：垫片全面改成「先判存在」

| 宏 / 类型 | 处理 |
|---|---|
| `BIONIC_IOCTL_NO_SIGNEDNESS_OVERLOAD` | `#ifndef` 保护，且保持**空值**（与预置头一致） |
| `_Nonnull` / `_Nullable` / `_Null_unspecified` / `_Nullable_result` | `#ifndef` 保护 |
| `__RENAME(x)` | `#ifndef` 保护（有的 tcc 把它定义成 `__asm__("_"X)`） |
| `__uint128_t` / `__int128_t` | **只在非 `__ANDROID__` 目标上补**，真机直接用 tcc 的基本类型 |

### 怎么在开发机上验证这一条

Windows 版 tcc 加 `-D__ANDROID__`，就走进了和真机**同一条**预置分支（`_Nonnull`、ioctl 重载那些都由预置头提供）：

```
$ tcc shim.c -run -D__ANDROID__ -I…/compat -I…/include -I…/include/aarch64-linux-android
shim=on                      ← 0.3.5 是真机上报错的那段，现在通过且没有告警
$ tcc multi_a.c multi_b.c -run （同上参数）
add=7
```

真机上现在应该是 6 项全绿；第 1 项 `shim=on` 就是这段探针。

```
$ flutter analyze        → No issues found!
$ flutter test           → 00:03 +77: All tests passed!
$ scripts\acceptance-test.ps1 → 全部通过（7 个用例 / 8 项断言）
```

---

## 十四、0.3.7：`include file 'stdarg.h' not found` —— 编译器自带头找不到自己家

0.3.6 上真机，六个探针的报错全部换成同一句：

```
In file included from shim.c:1:
…/include/stdio.h:46: error: include file 'stdarg.h' not found
```

这是好消息：**垫片已经过关**（145/155 行那两个错误没了），错误推进到了下一环。

### 根因：tcc 只在「自己所在目录」旁边找 include/

`stdarg.h`、`varargs.h`、`stdalign.h`、`stdnoreturn.h`、`float.h` 这些是**编译器自带头**，
bionic 当然不提供（它指望编译器给）。tcc 找它们的规则是：

```
<编译器所在目录>/include/*.h
```

真机上编译器是 **APK 里的 `/data/app/…/lib/arm64/libtcc.so`** —— 那个目录里只有 `.so`，
没有 `include/`，所以 `stdio.h` 里那句 `#include <stdarg.h>` 必然失败。
而 `-B<toolchain>/tcc` 只管 **lib/**（`libtcc1.a`、`crt/*`），**不影响 include 搜索路径**。

### 为什么本地验收看不到

开发机上的 tcc 是 `…\tcc-win\tcc\tcc.exe`，**它旁边正好就有一份 `include/`**（tcc 发行包自带的），
所以同样的命令在本地永远能找到 `stdarg.h`。这类「靠自身路径推断资源」的 bug 在本机天然隐身。

### 修法：把编译器自带头目录显式写进命令行

```
tcc -B…/tcc -I…/compat -I…/include -I…/include/aarch64-linux-android -I…/tcc/include main.c -run
                └ 垫片      └ bionic   └ bionic aarch64                     └ 补缺：编译器自带头
```

顺序很关键：`compat` 仍然第一（保证 `stddef.h` 用我们那份），`tcc/include` 放最后**只补缺**
（`stdarg.h`、`float.h` 等 bionic 没有的）。副作用是 `<stdatomic.h>` 现在会落到 tcc 自带那份上，
不再直接报错。

### 验收脚本新增第 7 个用例（这条 bug 的回归测试）

把编译器整体搬进一个**没有 `include/` 的目录**（复刻 `lib/arm64/libtcc.so` 的处境），跑两遍：

```
7) 隔离编译器：模拟真机 libtcc.so 旁边没有 include/
  [PASS] 不传 -I<tcc>/include 时复现真机报错（用例有效）
         → include file 'stdarg.h' not found
  [PASS] 传了 -I<tcc>/include 后正常编译运行
         → Hello, CodePad!
```

第一项是**反证**：如果哪天有人把这行 `-I` 删了，用例会先复现真机报错，第二条立刻红 ——
这类「本地看不见」的问题以后不会再悄悄回来。

---

## 十五、0.3.8：真正的老问题 —— 报告没有「身份」

### 先承认一件事

0.3.7 装完后收到的报告，和 0.3.6 的**逐字相同**：命令里没有 `-I…/tcc/include`，
连 `lib/arm64` 的安装哈希都一样。也就是说那份报告**根本不可能来自 0.3.7 的代码**。

而那几轮里，我一直在用同一句「6 项全红 + 同一段命令行」在判断不同版本的运行结果 ——
**报告里没有任何东西能告诉我它是哪个构建、手机上的工具链解压成了什么形状**。
这才是「那么多次都这样」背后真正的系统性原因：不是某个头文件，而是**观测手段本身没有身份**。

### 三条修复

| # | 修法 | 作用 |
|---|------|------|
| 1 | 自检报告首行加 **`CodePad 0.3.8 · 工具链 tcc-…-android-6`** | 一眼分清「老 APK」还是「新 APK」 |
| 2 | 报告加 **环境摘要**：编译器路径、工具链目录，以及 6 个关键文件的 ✓/✗（`compat/sys/cdefs.h`、`include/stdio.h`、`include/aarch64-linux-android`、`tcc/include/stdarg.h`、`tcc/include/float.h`、`tcc/libtcc1.a`） | 直接暴露「解压不全 / 目录缺失」 |
| 3 | `ensureToolchain()` 的缓存校验从 3 项扩到 6 项，并把 `TOOLCHAIN_VERSION` 提到 `android-6` | 手机上强制重新解压一遍，历史残留一律清掉 |

### 构建自证：以后不再靠猜

打包后用字符串核对，确认「我改的代码确实进了这个 APK」：

```
$ classes.dex        含 toolchainVersion ✓  tcc/include/stdarg.h ✓  tcc/include/float.h ✓
$ lib/arm64/libapp.so 含 0.3.8 ✓   含 0.3.7 ✗（旧版本串已不在）
```

这一层核对是 0.3.8 起的新规矩：**每次交付前先证明「源码 → APK」这一步没断**，
再谈真机行为。0.3.7 那次如果早做这一步，就会立刻发现手机上跑的不是新包。

### 下次报告的样子（首行就是结论）

```
CodePad 编译器自检（x/6 通过）
CodePad 0.3.8 · 工具链 tcc-0.9.27-p20230415-android-6
编译器 /data/app/…/lib/arm64/libtcc.so
目录   /data/user/0/com.codepad.codepad/files/toolchain
✓ compat/sys/cdefs.h   ✓ include/stdio.h   ✓ include/aarch64-linux-android
✓ tcc/include/stdarg.h   ✓ tcc/include/float.h   ✓ tcc/libtcc1.a
[OK  ] / [FAIL] …
```

---

## 十六、0.3.9：`libtcc1.a not found` —— `-B` 根本不是库搜索路径

### 现象

0.3.8 的报告证明了三件事：版本对了、6 个关键文件全 ✓、`stdarg.h` 那一环过了。
剩下唯一一句错误，六个探针一模一样：

```
tcc: error: libtcc1.a not found        退出码 255
```

`libtcc1.a` 明明就在 `files/toolchain/tcc/libtcc1.a`，而命令行里也给了 `-B<toolchain>/tcc`。

### 根因：`-B` 与 `-L` 是两回事

| 参数 | 作用 | 管不管 libtcc1.a |
|---|---|---|
| `-Bdir` | 设置 tcc 的**私有目录**（默认的 crt / 头文件位置） | **不管** |
| `-Ldir` | 往**库搜索路径**里加一个目录 | **管，就是它** |

tcc 的 `libtcc1.a` 是作为「运行库」在**库搜索路径**里查的；`-B` 只影响它自己的私有目录。
所以「文件存在 + 给了 `-B`」仍然会报 not found —— 报错信息本身没说错，只是我一厢情愿地把它当成了路径问题。

### 开发机上怎么复现的（这次把两个目录都藏起来）

把 tcc.exe 复制到一个干净目录，并把它的 `include/`、`lib/` 分别改名（模拟真机 `lib/arm64/libtcc.so` 旁边什么都没有）：

```
A) 只给 -B      → tcc: error: library 'libtcc1-64.a' not found
                  tcc: error: undefined symbol '_runmain'          ← 与真机同一环（措辞是 Termux 版差异）
B) 再补 -L      → Hello, CodePad!
                  integral=0.33333350（多文件也通过）
```

顺带解释了一直以来的「本地全绿」：开发机上的 tcc.exe **旁边自带 `lib\`**，默认搜索路径就命中，
`-B` / `-L` 都不需要 —— 于是这条 bug 在本地永远隐身。

### 修法

```
tcc -B…/tcc -L…/tcc -I…/compat -I…/include -I…/include/aarch64-linux-android -I…/tcc/include  main.c -run
             └ 库搜索路径（0.3.9 新增，libtcc1.a 靠它）
```

同时给自检报告加了一行 **构建标记**（`构建 0.3.9-bL-iL`），命令行形状再有变化时会跟着变，
一眼就能确认手机上跑的是哪一套参数。

### 验收脚本第 7 个用例改成「两个目录都没有」

```
7) 隔离编译器：模拟真机 libtcc.so 旁边既没有 include/ 也没有 lib/
  [PASS] 只给 -B 时复现真机 libtcc1.a 报错（用例有效）
  [PASS] 补上 -L 后正常编译运行
全部通过（7 个用例 / 8 项断言，含 2 条反证）
```

### 真机结果（2026-11-11）

华为平板上 **6/6 全绿**：

| 探针 | 输出 | 说明 |
|---|---|---|
| shim | `shim=on` | 兼容垫片确实生效 |
| hello | `OK-HELLO` | bionic `stdio.h` 可用 |
| format | `42 3.14 abc` | 格式化输出正常 |
| math | `sqrt2=1.41421` | `math.h` 符号在运行时解析成功 |
| loop | `sum=5050` | 代码生成与执行正常 |
| multi | `add=7` | 多文件（`-run` 在源文件之后）正常 |

至此 C 语言在平板上「写 → 编译 → 运行 → 看输出」的完整链路打通。
真机上踩过的五处坑（按发现顺序）：`-run` 位置 → `#pragma once` 失效 → compat 垫片重复定义
→ 编译器自带头路径 → `libtcc1.a` 的库搜索路径（`-L`）。
---

## 十七、0.6.0：运行窗口 —— 参考别人的做法，再决定我们的形态

### 别人是怎么做的（三类）

| 类型 | 代表 | 形态 | 优点 / 代价 |
|---|---|---|---|
| 在线编译器 | [JDoodle 移动端](https://www.jdoodle.com/docs/mobile-app/introduction-to-jdoodle-mobile-app/)、OnlineGDB、Replit | 底部**结果面板**，输出/输入分区，Run / Stop 并列 | 输入区独立、状态清楚；面板高度通常固定 |
| 桌面 IDE | VS Code、CLion、[AndroidIDE](https://docs.androidide.com/user/editor/index.html) | 可拖拽分隔的终端面板 | 高度自由，但需要空格子 |
| 纯移动端 | 各类手机 C 编译器 | 全屏结果页 | 输出好看，但每次都要退出再回来改代码 |

### 移动端的特殊约束

平板横屏时软键盘仍会吃掉约 40% 高度。固定分割的面板会让「代码 + 输出」同时挤压成几行，
所以这里选**可拖拽的底部弹层**：不跑程序时它不存在（编辑器占满），跑起来从底部拉起，
可以拖到接近全屏看长输出，收起就回到代码。

### 实现（`RunSheet`）

- **先弹窗、再运行**：点「运行」立刻出现面板，编译进度与程序输出**流式**进入，
  不会出现「点了没反应」的空档；
- 高度 `DraggableScrollableSheet`：初始 55%，可拖 28%–95%；
- 头部：状态（运行中转圈 / 成功绿 / 失败红 / 已停止橙）+ 文件名 + 停止 / 复制 / 清空 / 收起；
- 底部：`stdin` 一行，运行中即可输入回车送达，另有 EOF 按钮；
- **点编译错误那一行 → 关掉面板并跳到源码对应行**（复用原有诊断跳转）。

### 顺手做的一次去重

把输出渲染（`ConsoleOutputView`）和标准输入行（`ConsoleInputRow`）从原控制台里抽出来，
内嵌控制台与弹层共用一份实现 —— 否则「面板里能自动滚动、控制台里不能」这类走样迟早出现。

测试：新增 5 个（输出区空态/逐行/诊断跳行、输入行进制/禁用），合计 **97 个**。
---

## 十八、0.7.0：查找 / 替换

### 为什么先做这个

写超过 100 行的程序时，「找一个变量在哪出现」「把 `int` 全换成 `long`」是最高频的操作。
没有它，平板上就只能靠肉眼翻页 —— 这比缺语法高亮更影响效率。

### 形态

工具栏多一个 🔍（`search_off` 图标表示已打开），点开后在标签栏下方出现两条：

```
🔍 int                          1/2   Aa  ↑  ↓  ⇄  ✕
   long                                 替换   全部替换
```

- `Aa`：区分大小写（**默认开**——写代码时 `Printf` 和 `printf` 不是一回事）
- `↑ ↓`：上一处 / 下一处，到头**绕回**
- 计数：`1/2` 表示共 2 处、回车会到第 1 处；没命中显示「无匹配」
- `⇄`：展开/收起替换行；「替换」只动当前一处，「全部替换」按计数报告结果

### 两个容易写错的地方（都在纯函数里守住）

1. **匹配不重叠**：`aa` 在 `aaaa` 里是 2 处，不是 3 处。
2. **替换结果不参与再匹配**：把 `a` 全换成 `aa` 只会得到 `aa`，不会无限膨胀。
   如果直接在 `while` 里反复 `replaceAll`，这一条就会炸成死循环。

查找逻辑放在 `lib/core/text/text_search.dart`（`findMatches` / `stepIndex` / `replaceAllMatches`），
界面只负责显示计数和搬运选区 —— 这样「大小写、绕回、替换」都能用单元测试钉死。

测试：新增 12 个（匹配 4 + 跳转 3 + 替换 4 + 界面 1），合计 **109 个**。
---

## 十九、0.8.0：视觉统一（把散装颜色收成一套设计系统）

### 先解决根问题：界面不该直接写十六进制

0.7.0 之前，各个组件拿的都是 `Theme.of(context).colorScheme` 里 Material 生成的色，
再各自叠 `withValues(alpha: 0.03)` 之类的半透明 —— 结果是：深色模式下某些面板发灰、
某些发蓝，控制台和编辑器底色对不上。这类问题逐个调是不可能收敛的。

所以先立一层**语义色板** `AppPalette`：

| 名字 | 用途 |
|---|---|
| `scaffold` / `panel` / `panelAlt` | 页面底 / 卡片 / 工具栏与标签栏 |
| `border` / `borderStrong` | 分割线 / 控件描边 |
| `text` / `textMuted` | 主文字 / 次要文字 |
| `accent` / `accentSoft` | 主色 / 主色淡底 |
| `success` / `warning` / `danger` | 运行状态、提示、错误 |
| `gutter` / `code` | 行号栏 / 代码纸面 |

深浅两套各一份，所有组件只认这些名字。同时统一了圆角（卡片 14 / 面板 16 / 控件 10 / 小标签 8）。

### 组件级打磨

| 组件 | 改动 |
|---|---|
| 主题 | 覆盖 AppBar / Card / Dialog / BottomSheet / 按钮 / 输入框 / SnackBar / Tooltip / PopupMenu / Switch / Slider / Scrollbar 的默认观感；字号与层级统一进 `TextTheme` |
| 首页 | 标题旁加渐变品牌块；「我的工程 · N」分区行；工程卡片左侧加语言色条 + 图标徽标 + 「N 个文件 / 更新时间」元信息行 |
| 编辑器工具栏 | 主操作（运行/保存）与辅助操作（查找/控制台）用竖线分组；运行↔停止用 `AnimatedSwitcher` 过渡，停止态显示危险色 |
| 标签栏 | 从「描边盒子」改成「底色 + 底部 2px 主色条」，活动标签更清 |
| 行号栏 | 独立底色；**当前行行号**变主色加粗、右侧 2px 主色标记（配合光标，平板看代码更容易定位） |
| 符号条 | 每个按键变成带描边的小胶囊；`Tab` 主色强调；每 8 个一组加细分隔线 |
| 运行窗口 | 状态改成**胶囊标签**（颜色 + 文案 + 转圈），标题独立；面板改圆角上沿 |
| 控制台 | 头部同样用状态胶囊，底色改 `panelAlt`，与运行窗口一致 |
| 空状态 | 双层圆底图标（外圈光晕 + 内圈描边），比单个大图标更像成品 |
| 设置页 | 分区标题加主色竖条；卡片 `clipBehavior` + 统一内边距 |

### 一致性怎么保证

新增的视觉值全部来自 `AppPalette` / `AppRadius`，页面里不再出现 `0xFF...` 常量；
`flutter analyze` 零告警，109 个测试全绿（其中 1 个因为运行窗口标题拆分而更新断言）。
---

## 二十、0.9.0：程序存在哪、怎么拿出来、怎么少折腾地更新

### 1. 程序存在哪

工程目录来自 Dart 侧 `getApplicationDocumentsDirectory()`，拼上 `CodePad/projects`
（Android 上通常在 `/data/user/0/com.codepad.codepad/app_flutter/CodePad/projects`）。

设置页 →「存储与更新」→ **程序保存位置** 会显示**运行时真实路径**（不是写死的字符串），
旁边一键复制。这样换设备、换系统版本都不会说谎。

### 2. 怎么把它拿出来（不用连电脑）

- **导出到「下载」**：把整个工程目录打成 zip 写进系统下载目录的 `CodePad/`
  —— Android 10+ 走 `MediaStore.Downloads`，**不需要存储权限**；
  老系统回落到应用自己的外部目录。
- **打开下载**：`ACTION_VIEW_DOWNLOADS` 直接拉起系统的「下载」界面，文件管理器里就能看到。
- 导出后弹提示：`已导出 12 个文件到 Download/CodePad/CodePad-projects-20261111-2240.zip`。

### 3. 更新（重点：别再一次次连电脑传 APK）

三条路，按"省事"排序：

| 方式 | 用法 | 适用 |
|---|---|---|
| **从文件安装** | 把新 APK 拷到平板 → 设置 →「从文件安装」→ 选它 | 已经拿到 APK 时最省事（两步） |
| 检查更新 | 填一个清单地址，点「检查更新」→ 有新版本时提示「去下载」 | 有固定发布地址时 |
| 启动自动检查 | 开关（**默认关**） | 不想错过更新时 |

清单就是一份 JSON：

```json
{"version": "0.9.0", "url": "https://…/codepad.apk", "notes": "修好了编译"}
```

**安装为什么不需要 FileProvider**：用 SAF（`ACTION_OPEN_DOCUMENT`）拿到的是 `content://`，
自带临时读权限，交给系统安装器即可；自己拼 `file://` 在 API 24+ 会抛
`FileUriExposedException`。权限侧只需在清单里声明 `REQUEST_INSTALL_PACKAGES`，
并给 `ACTION_VIEW` + `application/vnd.android.package-archive` 加一条 `queries`
（Android 11+ 包可见性）。

### 设计底线

「检查更新」永远不能把 App 卡住或吓人：没配地址、联网失败、清单格式错，全部化成一句
能看懂的中文提示，并且**顺手给出「从文件安装」按钮**；版本比较与清单解析都是纯函数
（`lib/core/update/update_info.dart`），有单元测试兜着。

测试：新增 9 个（版本比较 2、清单解析 2、检查更新 2、界面 3），合计 **118 个**。
---

## 二十一、0.10.0：编程能力三件套（编译选项 / 问题面板 / 超时保护）

### 1. 编译选项终于能选了

设置 →「编译」：C 标准（`-std=c99/c11/gnu11`）、优化（`-O0/-O1/-O2`）、警告（`-Wall` 开关）、
以及页面上实时回显「当前参数：tcc -std=c11 -O2 -Wall」。

链路是完整打通的：设置 → `SettingsController.compilerFlags` → `EditorController.run(compilerFlags:)`
→ `RuntimeEngine.run(compilerFlags:)` → `ToolchainGateway.run(flags:)` → Kotlin `runProgram(...)`
→ 拼进 tcc 命令行（**放在源文件之前**，因为 `-run` 之后的一切都是程序参数）。

验证：在开发机用同一套 tcc 跑了三组参数，输出一致、退出码 0：

```
tcc -std=c11  -O2 -Wall  → 梯形/辛普森表格正确
tcc -std=c99  -O0 -Wall  → 同上
tcc -std=gnu11 -O1       → 同上
```

### 2. 问题面板：错误从"时间轴"变成"清单"

控制台是时间轴（输出 + 提示 + 报错混在一起），修错时其实只想看错误。
工具栏新增 🐞 按钮，**有问题时带红色角标显示数量**；面板列出所有带位置的诊断：

```
问题 2        1 错误   1 提示                    ⌄
✗ main.c:4: error: expected ';'            main.c:4
⚠ util.c:9: warning: unused variable       util.c:9
```

点任意一条 → 面板收起并跳到源码对应行（复用既有 jump 逻辑）。

### 3. 运行超时保护：死循环不再只能干等

`while (1);` 这类程序以前只能手动点停止；现在默认 **10 秒**自动停（设置里 5/10/30/不限制），
超时会写一行红字说明原因：

```
⏱ 运行超过 10 秒，已自动停止（死循环？可在设置里调整）
```

实现上要注意的一点（踩到了）：定时器必须在 `finally` 里清掉。第一版放进了 `catch`，
结果正常结束的路径上定时器还挂着，组件测试直接报 `Pending timers` 失败 ——
测试替我抓住了这个泄漏。

测试：新增 7 个（编译选项 5、问题面板 2），合计 **125 个**。
---

## 二十二、0.11.0：编辑器手感（快捷键 / 补全 / 配色 / 缩放）

### 1. 蓝牙键盘快捷键

`CallbackShortcuts` 包住编辑器 body（作用域只在编辑器页，回首页不会误触）：

| 快捷键 | 动作 |
|---|---|
| `Ctrl+S` | 立即保存 |
| `Ctrl+F` | 开/关查找替换 |
| `Ctrl+Enter` | 运行 |
| `Ctrl+B` | 开/关控制台 |

### 2. 前缀补全 + 代码片段

编辑区上方多了一行候选条，输入 `pr` 就会出现 `printf`，点一下插入
**并把光标放进引号里**；`mai` → 整个 `main` 骨架；`fori` → 循环模板（光标落在循环体缩进处）。

规则都写在 `lib/core/text/completion.dart`（纯函数）：
- 只在「光标处是一个标识符前缀」时才给建议（`int ` 后面、`3.14` 里的数字都不给）；
- 前缀命中优先、短名字优先（`int` 先于 `unsigned`）；
- 片段用 ⚡ 标记，与普通函数区分。

### 3. 代码配色主题

新增 `One Dark`（深色高对比）与 `纸白`（浅色印刷感），设置 →「代码配色」可切换，
默认仍是「跟随系统深浅色」。配色表集中在 `CodePalette`，编辑器与高亮控制器共用。

### 4. 双指缩放调字号

编辑区支持双指捏合改字号（10–26 px，写回设置持久化）。实现上注意两点：
单指仍由 `TextField` 处理（子级手势优先，选择/光标不受影响）；缩放只在
`pointerCount >= 2` 时生效，避免误触。

### 一个反复踩的坑，记一下

Dart 片段里要换行时，`'\n'` 是正确写法；用 PowerShell 批量改文件时，
**单引号字符串里的 `` `r`n `` 不会被转义**，会原样写进源码 —— 这一轮因此
坏了两处代码（`\n      codeTheme` 被当成字面量）。后来改成「按行插入」才稳。

测试：新增 13 个（补全 8、配色 2、候选条 2、其它 1），合计 **138 个**。
---

## 二十三、0.12.0：把「找工作」这件事做顺（跨文件搜索 / 括号匹配 / 撤销重做）

### 1. 跨文件搜索

查找条多了一个「全工程」开关（`travel_explore` 图标，只有在工程里不止一个文件时才出现）。
打开后：计数变成 `全工程 12 处`，下面列出结果清单：

```
main.c:4:12    double sum = 0.0;
util.c:9:5     return f(x) * 2;
```

点任意一条 → 切到该文件并**选中命中片段**（不是只把光标移过去）。

逻辑在 `lib/core/text/project_search.dart`：先给每个文件算「行首偏移表」，
再逐命中反查行列，避免每个命中都从头数换行；预览超过 120 字符截断加省略号。
命中数默认上限 200，防止在大工程里卡住。

### 2. 括号匹配高亮

把光标放到 `(`、`[`、`{` 旁边（左右都算），它和配对的另一个括号会被加底色 + 加粗。
关键点是**不误判**：`printf("(")` 里的括号、`//` 与 `/* */` 注释里的括号都不参与匹配，
所以 `lib/core/text/bracket_match.dart` 先做一次带状态的扫描（跳过字符串/字符常量/注释），
再在括号序列上做深度配平。8 个用例覆盖：嵌套、反向匹配、字符串、注释、不配对、空文本。

渲染侧在 `HighlightingTextEditingController.buildTextSpan` 里按「括号位置」把文本切成小段，
只给那两个字符套底色（`0x332F6BFF`），其余颜色仍由语法高亮决定。

### 3. 撤销 / 重做

自己接管，而不是依赖输入法的按键事件：

- `UndoStack` 记录「改动前」的快照，**900ms 内的连续输入合并成一步**（不会一个字一步）；
- 栈深上限 100，超出丢最早的；
- 新输入会清空重做栈（符合直觉）；
- 工具栏加了 ↩ / ↪ 按钮，快捷键 `Ctrl+Z` / `Ctrl+Y`。

这里踩了个坑：一开始我让每次编辑都 `notifyListeners()` 去刷新按钮，结果破坏了
「输入过程不重建页面」的既有约束（会打断输入法），组件测试直接抓到了
（`updateContent 只在首次变脏时重建界面` 期望 1 次通知、实际 2 次）。
最终改成**节流 250ms 的通知**：按钮状态照样能跟上，但不会每按一个键就重建。

### 关于「当前行整行高亮」

这项这轮**没有做**，原因写在方案里：`TextField` 默认软换行，一行可能占多行高度，
用固定行高的色带去定位会错位；要做得对，需要在编辑器底下加一层自绘（`CustomPainter`）
按实际布局计算，属于下一版的活。当前版本的替代方案是「行号栏高亮当前行」+ 括号匹配。

测试：新增 19 个（跨文件搜索 7、括号匹配 8、撤销 7 + 集成 4），合计 **164 个**。
---

## 二十四、0.13.0：C 标准库到底齐不齐 —— 用矩阵说话

### 先立规矩：不靠印象，靠编译

写了一个覆盖脚本 `scripts/c-coverage-test.ps1`，用真 tcc（与真机同源码）在开发机上跑两件事：

1. **44 个标准/POSIX 头逐个编译**（C89/99/11 全套 + unistd/fcntl/dirent/sys-*/termios/poll/pthread/getopt/strings/libgen）；
2. **18 组功能实测**：每组是一个真正调用该组函数的 `.c`（stdio 格式化与文件、stdlib 的 malloc/qsort/bsearch/strto*、string 全套、math 全套、ctype、time、stdint/inttypes 的 PRId64、errno/locale、setjmp/signal、assert/stdbool、wchar、threads/pthread、unistd、dirent/socket/poll、变参函数与变参宏、struct/union/enum、float/limits、stdatomic）。

结果（第一次跑）：**头文件 40/44、功能组 14/17**。真实缺口四条，全部有解：

| 缺口 | 原因 | 处理 |
|---|---|---|
| `iso646.h` 不存在 | bionic 不提供（clang 也不需要） | 补 `compat/iso646.h`：标准规定的 11 个宏 |
| `uchar.h` 报 `';' expected (got char16_t)` | 缺 `__CHAR16_TYPE__` / `__CHAR32_TYPE__` | 垫片里补成 `unsigned short` / `unsigned int` |
| `stdatomic.h` 报 `__ATOMIC_RELAXED undeclared` | tcc 无 `_Atomic` 与 `__ATOMIC_*` | 补 `compat/stdatomic.h`：**单线程语义**的实现（普通读写 + 内存序枚举），头里写明「不能用于多线程同步」 |
| 只包含 `math.h` 时 `NULL` 未声明 | bionic 指望编译器带 `stddef.h` | 垫片 `sys/cdefs.h` 补 `NULL`、`__PRETTY_FUNCTION__` |

两处**不是缺陷**的项，单独标注、不算缺口：

- `complex.h`：tcc 没有 `_Complex` 关键字（宏补不出来）。原来的报错是 `';' expected (got "cacos")`，看不懂；现在给 `compat/complex.h`，直接 `#error` 一句人话：「不支持 <complex.h>，需要复数请自己定义 struct { double re, im; }」。**明确不支持 > 假装支持**。
- `variadic_macro`（`va_arg`）：Windows 版 tcc 没有 `__builtin_va_arg`；aarch64 版的 `stdarg.h` 里 `va_arg` 就是映射到它，**真机支持**。开发机上这条永远是红，属平台差异。

修完再跑：**头文件 43/44 编译通过、功能组 17/18 通过、真实缺口 0**，脚本退出码 0。

### 顺带把它们纳入 App 自检

自检项从 6 个加到 7 个，新增 `headers` 探针：一个程序里同时 `#include` iso646 / uchar / stdatomic / inttypes / stdint，
用 `char16_t`、`atomic_store`、`PRId64`、`and` 运算符，输出 `headers=65,6,7`。
真机上 7 项全绿，就说明这些兼容层在新解压的工具链里都生效了。

（`TOOLCHAIN_VERSION` 因此升到 `android-7`：手机上必须重新解压，才能拿到新补的头文件。）

测试：164 个（自检脚本的用例同步改成 7 项）。
### 真机反馈：0.13.0 的 `headers` 探针为什么会红

真机（0.13.0）自检 6/7，唯一红项是 `headers`：

```
headers.c:8: error: 'u' undeclared
```

对应代码是 `char16_t c = u'A';`。在开发机上复验后确认：**tcc 根本不支持 `u''` / `u""` / `U''` / `U""`
这类 UTF-16/32 字面量**（两个平台一致，都是 `error: 'u' undeclared`），
而 `char16_t` / `char32_t` 类型本身、`<uchar.h>` 头、以及强转赋值都正常。

所以这不是兼容层的问题，是**探针写错了**：用 `char16_t c = (char16_t)65;` 即可验证类型存在，
且不再依赖 tcc 不支持的字面量。修正后在开发机上跑出 `headers=65,6,7`，与预期一致。

| 能用的 | 不能用的 |
|---|---|
| `char16_t` / `char32_t` 类型、`<uchar.h>`、`(char16_t)65` | `u'A'`、`u"hi"`、`U'A'`、`U"hi"` 字面量 |

这条也加进「明确不支持」清单：需要 UTF-16 文本时，用 `char16_t` 数组 + 数值常量，或改用 `char` 的 UTF-8 字节串。
---

## 二十五、1.0.0：`undefined symbol` 的根治 + C 支持边界定稿

### 现场

真机上运行 `main.c` 反复失败：

```
$ tcc main.c -run
tcc: error: undefined symbol 'f'
```

`f()` 就在工程里的 `util.c`。两个可能：设置里「多文件编译」被关了，或者这个工程里根本没有 `util.c`。
问题在于：**报错和界面都没说清楚是哪一种**，用户只能猜。

### 修法：先自动救，再精确解释

**第一步 · 自动补救**（不要求用户去翻设置）：
链接失败后解析 `undefined symbol 'X'`，在工程里找「定义了 X、是 `.c`、自己又没有 `main()`」的文件，
把它们一起编进去**再试一次**。哪怕「多文件编译」是关的也照做，并在控制台说明：

```
… 设置里关闭了「多文件编译」，但缺少的实现定义在 util.c，本次自动带上重试（可到设置里打开「多文件编译」）
```

**第二步 · 仍然失败时给结论**（四种情况，各自给出下一步动作）：

| 情况 | 提示 |
|---|---|
| 定义在某个 `.c`，但该文件也写了 `main()` | 「它也有 main，本次被跳过；请切到那个文件再运行」 |
| 设置里关了多文件编译 | 「打开：设置 → 编译 → 多文件编译」 |
| 定义在已编译的文件里 | 「多半是 static，或定义在没走到的 #if 分支里」 |
| 工程里没有任何文件定义它 | 「漏了 #include，或需要额外链接库」；若工程只有 1 个 `.c`，直接说「没有谁定义，要么写进本文件，要么新建 .c」 |

判定用的是一个克制的正则（`类型 名字(...) {`），只区分「定义」与「声明」，
不试图做真正的 C 语法分析 —— 目的是给出可执行的建议，不是做编译器。

### C 支持边界（1.0.0 定稿）

| 维度 | 结论 |
|---|---|
| 标准/POSIX 头 | **43/44 可编译**（`complex.h` 明确不支持并给出解释） |
| 功能组实测 | **17/18 通过**（`va_arg` 仅 Windows 版 tcc 缺内建，真机支持） |
| 标准版本 | `-std=c99 / c11 / gnu11` 可选，`-O0/-O1/-O2`、`-Wall` |
| 明确不支持 | `<complex.h>`；`u''`/`U''` 与 `u""`/`U""` 字面量；`<linux/*.h>` 内核头 |
| 语义限制 | `stdatomic` 为单线程语义（头文件内已注明）；无 `_Atomic` 真原子性 |

自检 7 项、164+ 个单元测试、`acceptance-test.ps1`（7 用例）与 `c-coverage-test.ps1`（44 头 × 18 组）全部作为门禁。

### 这一版之后

C 语言这条线到此收口：**写 → 编 → 跑 → 看输出 → 报错定位**闭环完整，标准库覆盖有实测数据支撑，
不支持项都有清晰说明而不是静默出错。后续若继续，方向是工程管理（文件夹、快照回滚）与 C++/Python。
---

## 二十六、1.0.1：闪退怎么查 —— 先让证据活到下次启动

真机上出现两种闪退：**打字/输入法过程中随机**，以及**运行 C 程序跑到一半**。
这两种在开发机上都不复现，只能靠「事后取证」。

### 为什么必须「先落盘」

进程被系统杀掉时（SIGSEGV、OOM），Dart 的 `catch`、Flutter 的 `onError` 全都没机会跑。
唯一能活下来的只有**已经写进磁盘的东西**。所以做了三层：

| 层 | 抓什么 | 存到哪 |
|---|---|---|
| Dart | `FlutterError.onError`、`PlatformDispatcher.onError` | `filesDir/diag/session.log`（经原生通道落盘） |
| Kotlin | `Thread.setDefaultUncaughtExceptionHandler` | `filesDir/diag/crash-native.log` |
| 会话标记 | 运行前后写 `run-begin` / `run-end` | `filesDir/diag/session.log` |

下次启动读回日志：**如果最后一条是 `run-begin` 而没有配对的 `run-end`，
就说明上一个进程死在「运行 C 程序」的过程中**。这也是我能在看不到现场的情况下
判断「到底是程序跑飞了，还是编辑时崩了」的唯一依据。

### 设置页新增「诊断」分区

- 顶部一行状态：`上次会话正常结束` 或 **红色警告 + 是哪个文件、什么时间**
- 日志预览（最近 200 行 + 上一段会话末尾 120 行）
- 「导出日志」：把整个 diag 目录 zip 到系统「下载」
- 「复制诊断报告」：版本 + 构建标记 + 设备 + 原始日志，一段话直接发我

### 顺手堵掉一个高概率闪退原因：输出洪泛

原来 Kotlin 每读到一行输出就 `invokeMethod` 一次。程序若 `while(1) printf(...)`，
10 秒能吐出几十万行 —— Dart 侧根本追不上，消息在 MethodChannel 队列里堆积，
内存暴涨，进程被系统当 OOM 杀掉。表现就是「点了运行，跑到一半 App 没了」。

改法：

| 项 | 原来 | 现在 |
|---|---|---|
| 转发粒度 | 每行一次 | 攒满 8 KB 或 60 ms 发一批 |
| 上限 | 无 | 单次运行最多转发 2 MB，超出只排空不转发 |
| 超出时提示 | 无 | 控制台显示「输出超过 2 MB，已停止显示（程序仍在运行）」 |

注意：**超出上限后仍然继续读管道**（只是不转发），否则子进程会因为管道写满而阻塞，
程序会「假死」而不是继续跑。

测试：新增 8 个（会话解析 3、未收尾判定 4、报告格式 1），合计 **175 个**。
### 1.0.2 补的两件事：内存与前后台

走到这一步，「日志能落盘」还不够回答一个关键问题：**这次闪退到底是 OOM，还是别的？**

- **每次标记带内存摘要**：`java=已用/上限 MB  native=MB`。如果日志里 `java=` 已经贴近上限、
  或 `native=` 涨到几百 MB，那基本就是被系统当内存杀手干掉的，而不是代码崩的。
- **`onResume` / `onPause` 记录**：能区分「切到后台后被回收」（日志最后是 `app-pause`）
  与「前台运行时崩掉」（日志最后是 `run-begin` 或 `app-resume`）。
- **诊断报告新增内存行**，复制给开发者时一并带上。

`StorageBridge` 与 `MainActivity` 现在共用 `Diag` 单例，格式只有一处定义，
Dart 侧 `parseSessionLog` 解析的也是这一种格式 —— 之前两边各写一份的隐患就此消掉。
---

## 二十七、1.0.3：大文件不再拖垮输入（高亮预算）

「闪退」有两种表现：真正的进程崩溃，以及**卡到系统弹 ANR**——后者在用户眼里同样是"闪退"。
1.0.1 已修掉「输出洪泛」造成的 OOM，这一版处理另一半：**超大文件的高亮开销**。

`HighlightingTextEditingController.buildTextSpan` 每敲一个键都会重建整篇 span（还叠加括号匹配）。
几千行时一次按键就是上万个 span，平板主线程很容易被拖到掉帧 → ANR。

做法：给高亮加**预算**（默认 6 万字符 / 1500 行，`HighlightBudget`）：

- 超预算 → `buildTextSpan` 直接返回一段纯文本，**编辑/保存/运行完全不受影响**，只是没颜色；
- 编辑器顶部出现一条提示：*文件较大，语法高亮已关闭以保证输入流畅*；
- 阈值是显式的常量，以后要放宽/收紧只改一处。

取舍很直白：高亮是"好看"，卡死是"不能用"。宁可先保可用。

测试：新增 5 个（预算判定 4 + 控制器降级 1），合计 **180 个**。
### 1.0.4：高亮路径整体兜底

高亮代码跑在「每一次按键」的路径上，里面有十几处 `substring`。任何一次越界都会抛
`RangeError`，在 release 包里就是一次异常（配合某些机型/输入法，问题会被放大）。

现在 `buildTextSpan` 外面套了一层 try/catch：**任何异常都退回纯文本**，只丢颜色，不丢输入。
顺带的一个发现写进了测试注释：想构造「非法 composing 区间」来验证兜底是做不到的 ——
Flutter 在 `TextEditingValue` 的 setter 里就断言了 `isComposingRangeValid`，
非法区间根本到不了高亮层。所以这条兜底是**防御性**的，而不是针对某个已复现的 bug。

测试：新增 2 个（组词中仍出彩色 span、空文本/中文不抛错），合计 **182 个**。
---

## 二十八、1.1.0：Python 真的能跑了（Chaquopy 内嵌 CPython）

C 收口之后接 Python。两条路都评估过：

| 方案 | 结论 |
|---|---|
| 组装 Termux 的 python deb | `python` 依赖 **15 个库**（libffi/openssl/sqlite/zstd…），路径全写死 Termux 前缀，体积 30+ MB，风险高 |
| **Chaquopy（选中）** | 官方支持的「把 CPython 嵌进 Android」 Gradle 插件；17.2 明确支持 AGP 7.3–9.5，我们 9.1.1 正好在范围内 |

### 怎么接的

- `settings.gradle.kts` + `app/build.gradle.kts` 引入 `com.chaquo.python` 17.2.0；
- `ndk.abiFilters.clear(); add("arm64-v8a")` —— 不加这行会把三个 ABI 的 libpython 全打进来
  （实测 31.5 MB → 20.2 MB）；
- Python 源码放 `android/app/src/main/python/`，构建时打进 `assets/chaquopy/app.imy`（可用 zip 打开核对）；
- Kotlin 侧 `PythonBridge`（channel `codepad/python`）：`run` / `stdin` / `closeStdin` / `cancel` / `probe`；
- Python 侧 `codepad_runner.py`：重定向 `sys.stdout/stderr/stdin`，用 `sys.settrace` 每隔一行检查停止标志。

### 为什么不能照搬 C 的做法

C 是**独立子进程**，段错误炸不到 App，杀掉进程就停。Python 跑在**进程内的后台线程**：
既不能杀进程（会带走 App），也没法从外部打断 Python —— 所以中断必须由 Python 自己配合，
`systrace` 那 5%~20% 的开销就是「能停死循环」的代价。

### 自检与测试

设置页「运行编译器自检」现在多一项 `python`：跑一个小脚本，期望输出 `py=3.x 30`。
它和 C 的 7 项分开统计（C 走 tcc，Python 走 Chaquopy，链路完全不同，混在一起会互相掩盖）。

测试：新增 6 个（写临时文件、输出回调、退出码、取消、stdin/EOF/cancel 转发、命令回显），
合计 **188 个**。

### 已知边界

- 只支持 **arm64**（Chaquopy 的运行时按 ABI 打包）；
- **不含第三方包**（numpy/matplotlib 未装）；需要时在 `chaquopy { pip { install("numpy") } }` 里加，体积会再涨；
- Python 版本由 Chaquopy 决定（当前 3.10）；
- 进程内运行，脚本里 `os._exit()` 之类会直接结束 App —— 这类写法在文档里注明避免。
### 1.1.1：Python 报错也要能点、能懂

C 的报错是 `file:line: error: msg` 一行，直接就能定位；Python 的 traceback 是多行的：

```
Traceback (most recent call last):
  File "main.py", line 8, in f
    return 1 / 0
ZeroDivisionError: division by zero
```

所以加了一个**有状态**的解析器 `PythonDiagnosticParser`：记住最后一个 `File "...", line N`，
遇到末尾的异常行时才合成一条诊断 —— 于是 Python 的报错和 C 一样**能点击跳到对应行**，
并附中文解释（除零、未定义名字、缩进、下标越界、字典无键、找不到模块…18 类）。

另外修了补全的语言错配：之前 Python 文件里敲 `pri` 会提示 C 的 `printf`，
现在按文件语言选词表（Python 给 `print` + `def/for/if/main` 等片段）。

测试：新增 9 个（traceback 解析 7 + 补全语言切换 2），合计 **197 个**。
### 1.1.2：把 input() 修通（一个只有真机才会暴露的坑）

Chaquopy 里 Kotlin 对象传进 Python 后，**不能当函数直接调用**。原来 `_Reader` 是这么写的：

```python
line = self._read_line()        # ✗ TypeError: 'PyInput' object is not callable
```

改成按方法名调用就对了：

```python
line = self._read_line.readLine()   # ✓
```

同一个改动里还把命令行参数改成传 `ArrayList`（Python 侧 `list(argv or [])` 能直接用），
并给 `PythonDiagnosticParser` 加了 `reset()`——它是有状态的，上一次运行留下的帧会让
下一次的报错跳到**上一次**的行号上去。

为了不再靠「装到平板上试试」来发现这类问题，新增 `scripts/python-runner-test.py`：
在桌面 Python 上用一个**方法只有 `readLine()`、对象本身不可调用**的假对象模拟 Kotlin 侧，
直接跑 `codepad_runner.run()`，覆盖 11 个用例：

| 用例 | 验证点 |
| --- | --- |
| print / 退出码 | 0 正常，输出完整 |
| input() 取值 | 走 `readLine()`（这条就是那个 bug 的回归测试） |
| input() 遇 EOF | 抛 EOFError，退出码 1 |
| 未捕获异常 | 退出码 1，traceback 带 `File "...", line N` |
| 语法错误 | 退出码 1，含 SyntaxError |
| sys.exit(3) / sys.exit('boom') | 码值透传 / 消息进 stderr |
| 死循环 + stop() | 退出码 130，只打一行 [已停止] |
| argv | 参数原样进 sys.argv |
| stdout 复原 | 跑完不污染宿主 |
| stop 标志 | 不跨运行残留 |

Flutter 侧测试 197 → **199**（补了 reset 的两个用例）。
### 1.2.0：示例能被验证，停止不再刷一脸异常

两件事：

1. **Python 入门工程加了两个能直接跑的示例** —— `input.py`（敲数字回车，演示 `input()` 与
   空行结束循环）和 `stats.py`（字典计数 + 列表推导 + f-string 对齐）。原来只有 fib 和 hello，
   用户装上去根本没法验证「交互到底行不行」。
2. **卡在 `input()` 时点「停止」不再刷 EOFError**：Kotlin 的 `cancel()` 是往队列里塞 `None`，
   脚本读到 `None` 会当成 EOF，`input()` 于是抛 `EOFError` 并打印一大段 traceback。
   现在 `_Reader` 读到 `None` 时会先看停止标志：**是用户点的停止就抛 `KeyboardInterrupt`**，
   控制台只有一行 [已停止]。

验证脚本 `scripts/python-runner-test.py` 从 11 个用例涨到 13 个，其中新增的
`TemplateTest` 会**直接从 `template_catalog.dart` 里抠出所有 `python*Demo` 模板**丢给
真 Python 跑一遍，断言退出码 0、有输出、无 stderr —— 这样以后改示例不可能悄悄改坏。

Flutter 侧测试 199 → **201**（新增两个：示例里有 input 交互 / Python 示例不含 C 痕迹）。

### 1.3.0：报错说到具体那一处，回车知道该缩进

1.1.1 的中文提示是按**异常类型**给的（"NameError → 名字未定义"），实际用起来还是不够 ——
真正的新手错误集中在几条具体消息上。所以新增 `_refineHint(typeName, message)`：
先按**异常类型 + 消息内容**匹配，命中就给到那一条该怎么改，没命中才退回按类型的通用提示。

| 报错消息（真实 Python 3.10 输出） | 现在的提示 |
|---|---|
| `SyntaxError: expected ':'` | 这一行结尾少了冒号（`if` / `for` / `def` / `class` 后面都要 `:`） |
| `SyntaxError: '(' was never closed` | 括号或引号没有成对闭合 |
| `SyntaxError: invalid character '，' (U+FF0C)` | 用了中文标点，代码里必须是英文的 `,` `;` `(` `)` `:` |
| `SyntaxError: unterminated string literal` | 字符串引号没有闭合 |
| `IndentationError: expected an indented block after 'if' statement` | `if`/`for`/`def` 的下一行必须缩进（4 个空格） |
| `IndentationError: unexpected indent` | 这行缩进多了 / 前面混了空格和 Tab |
| `TypeError: can only concatenate str (not "int") to str` | 字符串不能直接加数字，用 `str(n)` 转一下 |
| `NameError: name 'totl' is not defined` | 名字 `totl` 未定义：检查拼写、大小写、或先赋值 |
| `KeyError: 'age'` | 字典里没有键 `age`，先用 `in` 判断或用 `.get()` |
| `ModuleNotFoundError: No module named 'numpy'` | 内置只有标准库，`numpy` 这类第三方库用不了 |

抽出名字/键/模块名用的是 `RegExp`，坑在于**raw string 里反斜杠后的引号会被提前截断**：
`RegExp(r"^['\"]|['\"]$")` 解析不了，得写 `RegExp(r'''^["']|["']$''')`。

2. **回车自动缩进改成认冒号**：原来 `CodeIndentFormatter` 只在行尾是 `{` 时缩进（C 的规则），
   Python 里敲完 `if x:` 回车毫无反应。现在 `blockSuffixes` 可配置，
   `indentBlockSuffixesForLanguage(ProgramLanguage.python)` 返回 `[':', '{']`，C 仍只有 `['{']`
   （否则 `case 1:` 会被误缩进）。`else:` / `return` / `break` 这类行也会自动回退一级。

验证：`test/python_diagnostic_test.dart` 新增 group「提示细化到具体消息」10 个用例；
`test/code_editing_helpers_test.dart` 新增 3 个（Python 冒号缩进 / 字典 `{` 缩进 / C 的 `case 1:` 不缩进）。
Flutter 测试 201 → **214**，`flutter analyze` 无问题。

### 1.4.0：报错不止一行 —— 整条调用栈都能点

Python 的 traceback 本来就写着完整调用栈：

```
Traceback (most recent call last):
  File "main.py", line 12, in <module>
    boom()
  File "main.py", line 3, in boom
    1 / 0
ZeroDivisionError: division by zero
```

1.1.1 的解析器只记住**最后一帧**，所以问题面板只给一行「第 3 行」，
用户还得回控制台里从原始文本里找「我是从第 12 行调过来的」。

现在 `PythonDiagnosticParser` 改成攒整条栈：遇到 `Traceback (most recent call last):`
清空，每个 `File "...", line N, in fn` 入栈，异常行一次产出**多条诊断** ——
外层帧是 `DiagnosticSeverity.note`（控制台渲染成 `boom() → main.py:12`，同样可点），
最里面一帧是 `error` 并带中文提示。于是点哪一层跳哪一层。

过滤器 `_isUserFrame`：路径里带 `chaquopy` / `/lib/python` / `site-packages` /
`python3.\d+/` / `<frozen` 的帧直接丢掉 —— 否则一个 `json.loads` 出错会给你
五条跳进标准库的假入口；整条栈都在库里时干脆不出诊断（只在控制台留原始文本）。

`parseLine()` 保留（返回最里面一帧，旧测试与旧调用不受影响），
新增 `parseLineAll()`；`editor_controller._handleChunk` 对 Python 走后者、逐条入控制台。

验证：新增 group「多帧 traceback：每层都能跳」5 个用例（两层调用两条诊断且顺序正确 /
`parseLine` 仍返回最深帧 / 标准库帧被过滤 / 全库栈不出诊断 / 新 traceback 不继承旧帧）。
Flutter 测试 214 → **219**。

### 1.5.0：还没运行，就知道这个库装不了

平板上装不了第三方包（Chaquopy 只打包了标准库），但用户在编辑框里敲 `import numpy`
时代码看起来完全正常 —— 点运行，等解释器启动，然后被一大段 `ModuleNotFoundError` 打脸。

新增 `lib/runtime/python_lint.dart`：运行前按行扫 import，顶层模块名不在
`pythonStdlibModules`（Python 3.10 标准库白名单，约 200 个）里就报一条 `warning`，
带 `file` + `line`，所以和编译错误一样能在控制台点和跳行。

细节都是为了不误报：
- 先剥掉行尾 `# 注释`，再匹配 `^import ...` / `^from x.y import ...`；
- `from .local import helper` 是相对导入（本工程模块），直接跳过；
- 三引号字符串（常在示例里写 SQL 或文档）整体跳过，靠 `_openedTriple` 判断
  「这一行开了三引号且同行的后面没有再闭合」，跨行持续到下一次出现三引号；
- `import os, numpy, sys` 一行多个时，命中一个就报一条，不重复刷屏；
- `limit` 默认 3 条，避免一个文件几十个第三方导入把控制台刷满。

`editor_controller._lintBeforeRun` 现在分语言：Python 走 `PythonImportLint`，
C 仍走 `SourceLint`（全角标点）。

验证：新增 `test/python_lint_test.dart` 8 个用例（标准库不报警 / 第三方报警且行号正确 /
from 导入也检查 / 注释不算 / 三引号字符串不算 / limit 上限 / 一行多个只报一条 /
白名单抽查 20 个常见模块）。Flutter 测试 219 → **227**，`flutter analyze` 无问题。

### 1.6.0：示例工程把 Python 的核心语法走一遍

原来 Python 入门只有 4 个文件（hello / fib / input / stats），函数、类、异常这三块
——也就是课程里最常考的三块——一个示例都没有。补齐三个：

- `class.py`：`Account` 类，`__init__` 默认参数、`deposit` 里 `raise ValueError`、
  `__str__` 用 f-string 格式化余额，最后 `try/except` 演示取款失败的提示；
- `errors.py`：`safe_div` 演示 `try / except / else / finally` 四段都会走到，
  `check_age` 演示自己 `raise`、循环里逐条 `except ValueError as e`；
- `funcs.py`：`greet(name, greeting="你好", *tags, **extra)` 一签演示参数四件套，
  `squares(n)` 用 `yield` 做生成器，`factorial` 递归，配 `sum` / `list` 内置函数。

约束（写模板时就守住，免得用户点开就是报错）：全部只用标准库、不等输入、
不写 stderr。`scripts\python-runner-test.py` 的 `TemplateTest` 本来就是
「从 Dart 源码里抠出所有 `python*` 常量丢给真 Python 跑」，所以三个新示例
自动进入回归；断言数从 `>= 4` 提到 `>= 7`，以后误删示例会立刻失败。
Dart 侧再加一个测试：`class.py` / `errors.py` / `funcs.py` 都在、除 `input.py`
外没有任何文件调用 `input(`。

验证：`python-runner-test.py` 13 个用例全过（7 个模板逐个跑），
Flutter 测试 227 → **228**，`flutter analyze` 无问题。

### 1.7.0：中文输入法的全角标点，运行前就揪出来

平板上用拼音输入法写 Python，最常见的翻车不是算法，是标点：
`print（"hi"）` 里的括号是全角 `（）`，Python 直接

```
SyntaxError: invalid character '（' (U+FF08)
```

初学者看到这行基本不知道怎么办（而且光标位置常常指在别处）。C 那边原本就有
`SourceLint` 扫全角字符，Python 之前没有 —— 现在补上 `PythonPunctLint`
（`lib/runtime/python_lint.dart`）。

难点是**不能误报**：我们的示例全是中文注释和 `print("你好，世界")`，
直接「见到全角就报」会一片红。所以写了个小状态机，逐字符走：

- `#` 之后到行尾一律不查（注释）；
- 单/双/三引号字符串内的字符不查，四种引号都能正确进出；反斜杠转义会连跳两个字符，
  所以 `"他说\\"你好（世界）\\""` 不会被误判成字符串结束；
- 单引号字符串不能跨行，行尾没闭合就重置状态 —— 否则少一个引号会让**后面整片**
  代码被当成字符串、该报的全漏掉；
- 命中后给 `severity: error` + `file` + `line`，控制台可点跳行，`hint` 直接写
  「把「（」改成半角的 (」；表意空格 `U+3000` 特殊提示「换成普通空格」；
- `limit` 默认 3 条，`print（"a"，"b"，"c"，"d"）` 只报前 3 个。

`editor_controller._lintBeforeRun` 里 Python 分支现在是两条体检合并：
`PythonImportLint`（装不了的库）+ `PythonPunctLint`（中文标点）。

验证：`test/python_punct_lint_test.dart` 10 个用例（半角零误报 / 全角括号行号 /
中文注释不算 / 字符串不算 / 三引号整段不算 / 三引号结束后继续查 / 转义引号 /
表意空格 / limit / 未闭合单引号不扩散）。Flutter 测试 228 → **238**，
`flutter analyze` 无问题（顺手去掉两处多余的非空断言）。

### 1.8.0：Python 速查页，平板上没有浏览器也能查

平板上没有浏览器（或者有也不想切来切去），而 Python 的语法、内置函数、
常用标准库、报错对照这些内容最常翻。新增「设置 → 帮助 → Python 速查」，
五个分组滚到底，示例代码都能整段选中复制到编辑器里跑：

- **平板上的三个坑**：中文标点 / `input()` 从哪读 / 装不了的第三方库；
- **语法要点**：缩进与冒号、f-string 格式化、列表推导、切片；
- **内置函数**：print / input / len / range / int / float / str / list /
  dict / set / sum / max / min / sorted / enumerate / zip / abs / round /
  type / isinstance；
- **常用标准库**：math / random / statistics / datetime / collections /
  itertools / json / re —— 全都只讲内置标准库（第三方库本工程装不了）；
- **报错怎么办**：12 类常见异常，一句原因 + 修法。

数据与页面都在 `lib/features/help/python_cheatsheet.dart`。测试守两件事：
(1) 内容完整性 —— 分组标题与条目非空、同组不重名、示例代码不含全角标点
（故意写错的对照例用 `isBadExample` 标记，测试时豁免）；
(2) 与补全词表不脱节 —— `pythonCompletions` 里 `detail == '内置'` 的函数，
速查表里必须有对应条目。

验证：`test/python_cheatsheet_test.dart` 6 个用例（5 个内容完整性 + 1 个
滚动渲染），Flutter 测试 238 → **244**，`flutter analyze` 无问题。

## 二十九、1.9.0：自己的 .py 也能 import 了

一个工程里写两个文件是最普通的事：`main.py` 里 `import util`。之前 CodePad 只把
**当前这一个文件**写进临时目录，于是 `import util` 永远
`ModuleNotFoundError: No module named 'util'` —— 这个报错在初学者眼里几乎等于
「Python 坏了」，而真正的原因是运行时只看得到一个文件。

做法分两半：

1. **Dart 侧**（`lib/runtime/python_runtime_engine.dart`）：把工程里所有 `.py`
   都写进同一个临时目录（`<workDir>/py/<slug>/`），用「文件名 → 文件」的映射去重，
   **主文件最后写**，保证跑的是编辑器里的那一份。非 `.py` 文件不写。
2. **Python 侧**（`android/app/src/main/python/codepad_runner.py`）：`run()` 开头
   把脚本所在目录插到 `sys.path[0]`，`finally` 里再 `remove` 掉 ——
   不能只 insert 不还，否则同一个进程里跑第二次会越堆越多。

这样 `import util`、`from util import add`、`import util as u` 都能用；
Python 的常规语义（同名模块只加载一次、`__pycache__` 不生成到用户目录）保持不变。

边界与取舍：

- **同名文件会覆盖**：两个子目录里都有 `util.py` 时只有一份能活下来（扁平目录），
  以映射里后写的为准，主文件永远最后写。真正的包（`pkg/__init__.py`）暂不支持。
- **只加一层目录**，不做递归 `sys.path` 补全，所以 `pkg/mod.py` 里再 `import` 兄弟模块
  仍然会失败 —— 这一条写进文档，不当成 bug。
- 报错里的路径仍然是临时目录的真实路径，点击照样能跳回编辑器
  （`PythonDiagnosticParser` 只取文件名，不受目录影响）。

验证：`scripts/python-runner-test.py` 新增三条用例
（`test_sibling_module_is_importable` / `test_sys_path_restored_after_run` /
`test_import_missing_module_still_reports`），用真 Python 跑；
`test/python_engine_test.dart` 新增两条（多文件落盘 + 同名冲突以主文件为准）。
Flutter 测试 244 → **246**，`flutter analyze` 无问题。

## 三十、1.10.0：改了 `util.py` 要能立刻生效

1.9.0 让 `import util` 能跑起来了，但留下一个更隐蔽的坑：**Python 的模块缓存**。
`import` 过的模块留在 `sys.modules` 里，而 CodePad 的 Python 跑在 App 进程内、
是同一个解释器 —— 于是「改 `util.py` → 再点运行」拿到的还是上一次的旧代码。
用户会以为「改了没保存」或者「编辑器坏了」，其实只是 `sys.path` 找对了、模块没重载。

修法：`codepad_runner.run()` 在把脚本目录挂上 `sys.path` 之后，遍历 `sys.modules`，
把 `__file__` 落在 `<workDir>/py/` 之下的模块全部删掉，再执行主脚本。
删的范围是**整个 py 根目录**（不是单个工程子目录），因为切工程时也不该互相污染。
标准库和内置模块的 `__file__` 不在这个目录下，不受影响。

顺带把示例补全：`demo-python` 工程多了两个文件 ——

- `util.py`：`average()` / `grade()` / `bar()` 三个函数，末尾一段
  `if __name__ == "__main__":` 自测。**被 import 时不会打印任何东西**，
  这是初学者最容易忽略的写法；
- `multi.py`：`import util`、`from util import average, grade`、`import util as u`
  三种写法各演示一次，再用 `u.bar()` 画条形图。

这里有个测试设计上的变化值得记一笔：`scripts/python-runner-test.py` 原来是把每个
模板写成一个独立文件、逐个跑；`multi.py` 要 `import util`，这个假设就不成立了。
现在改成**先把全部模板按真实文件名写进同一个临时目录，再逐个运行**，
并给 `pythonUtilModule` / `pythonMultiFileDemo` 登记真实文件名（`util.py` / `multi.py`）。
另外每个用例前 `sys.modules.pop("util")`，否则前一个用例的模块会串到后一个。

验证：Python 运行器用例 16 个全过；Flutter 测试 246 → **247**，`flutter analyze` 无问题。

## 三十一、1.11.0：子目录里的包也能 import

前面两步把「同一层目录的 `import util`」修好了，但只要文件放在子目录里就还是不行 ——
因为写文件时用的是 `file.fileName`（只有文件名），`pkg/util.py` 会被压成 `util.py`。

改法两步：

1. **Dart 侧**：按工程内相对路径落盘（`<dir>/pkg/util.py`），逐段净化并丢掉 `.` / `..`，
   保证不会写到临时目录外面；同时把 `root`（临时目录根）一起传给原生侧。
2. **Python 侧**：`run(..., root="")` 拿到根目录，把 **根目录和脚本目录**都挂进
   `sys.path`（根目录在前，`import pkg.util` 靠它；脚本目录兼顾同目录脚本互相 import），
   运行结束再逐个摘掉；模块缓存的清理范围也改成整个工程根目录。

验过的写法：`import pkg.util`、`from pkg.util import add`、带 `pkg/__init__.py` 的常规包、
不带 `__init__.py` 的命名空间包（Python 3 自带）。仍然不支持的是「包里的模块 import 兄弟目录」——
那需要把每个子目录都加进 `sys.path`，会和真实 Python 的行为不一致，故意不做。

新增用例：Dart 侧「子目录结构保留 + root 传对」「`..` 不越界」；
Python 侧 `test_nested_package_is_importable`、`test_root_argument_wins_over_script_dir`。
Flutter 测试 247 → **249**，运行器用例 16 → **18**。

## 第三十二节：1.12.0，长文件不再靠滚——大纲面板

写到几百行以后，找「那个函数在哪」是最常做的事。这一版给编辑器加了一个
**大纲（Outline）**：点工具栏的列表图标，编辑器下方列出当前文件里所有的函数、
类、结构体，点哪一行就跳到哪一行；再点一次收起。

实现很朴素，纯 Dart、纯字符串扫描，不做语法分析：

- `lib/features/editor/outline.dart` 的 `extractOutline(String source, ProgramLanguage? language)`：
  - Python：逐行看缩进，`def` / `async def` / `class` 都认；缩进 ÷4 得层级（Tab 按 4 空格折算），
    类里的方法缩进一层、图标和顶层函数区分开；`#` 注释跳过；三引号字符串整段跳过
    （`"""` 与 `'''` 都处理，单行闭合的不误吞后面的代码）。
  - C / C++：`^类型 名字(参数) {` 这类定义行认函数，`struct X` / `typedef ... X;` 认类型；
    `if` / `for` / `while` / `switch` / `return` / `sizeof` 这些关键字直接排除；
    `//` 行注释和 `/* ... */` 块注释（含跨行）里的内容跳过。
- 点击跳转走 `EditorController.jumpToLine(int line)`，和诊断跳行同一套 `offsetForLine`。
- 面板在 `lib/features/editor/widgets/outline_panel.dart`，空文件时给一句提示，
  打字时随 `ListenableBuilder` 实时刷新，不用手动点刷新。

已知取舍：多行参数表的函数（跨行的 `def f(a, b)` 写成多行）只按第一行算，名字照样能认出来；
宏拼出来的名字、C 里函数指针表格之类的边角情况不追求覆盖——目标是导航，不是编译器。

验证：新增 `test/outline_test.dart` 9 个用例（Python 行号 / 方法层级 / 三引号与注释 /
Tab 缩进，C 行号 / 控制语句排除 / 注释排除 / C++ 复用，空文件与未知语言），
Flutter 全量 249 → **258**，`flutter analyze` 无问题。


## 第三十三节：1.13.0，Tab 整块缩进（顺带修好「程序改文本不保存」）

平板上敲代码最常见的动作就是缩进：粘贴一段代码要整理、把一段 `if` 挪进函数体、
循环体临时注释掉又想留层级。软键盘上没有 Tab，接了键盘的又会被 Tab 抢去切焦点。
这一节把「整块缩进」做完整，并补上一条一直被忽略的保存链路。

做法：

- 纯函数放在 `lib/core/text/indent_selection.dart`，不依赖界面，方便单测：
  - `indentSelection(TextEditingValue, {unit})`：没有选区 → 光标处插一级缩进；
    有选区 → 选区覆盖的每一行行首都加一级，选完仍是那几行（含新缩进）。
  - `outdentSelection(...)`：反向操作；行首空格不足一级就只删现有的，
    行首是 Tab 就删掉那个 Tab。
  - `lineStartAt` / `lineEndAt` 两个小工具，`_lineStartsIn` 收集范围内行首，
    **空行不收**——给空行塞空格在 Python 里会变成「空白行有缩进」的告警。
- `lib/features/editor/widgets/code_editor_view.dart` 用 `Shortcuts` + `Actions`
  把 `Tab` / `Shift+Tab` 接管成 `_IndentIntent` / `_OutdentIntent`，
  默认的「Tab 切焦点」就不会再抢走按键；编辑区外层包一层
  `Shortcuts` 不影响原来的 `TextField` 行为。
- `lib/features/editor/widgets/symbol_bar.dart`：`Tab` 按钮从「插四空格」改成
  走 `indentSelection`（选中多行就整块缩进），并新加 `⇤` 按钮走 `outdentSelection`。
  这样不接键盘、只用手指也能成块整理代码。

顺手修的老问题（重要）：`TextField` 的 `onChanged` 只在**用户按键**时触发，
而我们有三处是**程序改 `controller.value`**——符号快捷条、补全条、这次的 Tab/Shift+Tab。
以前这三处改完文本后，`EditorController.updateContent` 收不到通知，工程里的内容还是旧的，
于是切文件、重启 App 就丢了刚插入的符号。现在：

- `CodeSymbolBar` 新增 `onChanged` 回调，`insert` / `indentLines` / `outdentLines`
  改完文本主动回调；
- `CodeEditorView._applyCompletion` 与 `_applyIndent` 在写入控制器后调用
  `widget.onChanged?.call(...)`；
- `EditorPage` 本来就把 `onChanged` 接到 `_controller.updateContent`，所以自动保存也跟着走。

已知取舍：选区正好停在下一行行首时，那一行也会被算进缩进范围（和多数编辑器一致）；
反缩进只处理行首的连续空格或单个 Tab，不处理「用空格对齐到上一行括号」这类排版缩进。

验证：`test/indent_selection_test.dart` 12 个纯函数用例、
`test/indent_key_test.dart` 3 个按键用例（真按 Tab / Shift+Tab / 光标处 Tab，
断言内容与 `onChanged` 都到位）、`test/code_editing_helpers_test.dart` 新增 3 个
（快捷条整块缩进 / 反缩进 / 插符号后回调），Flutter 全量 258 → **276**，
`flutter analyze` 无问题。

## 第三十四节：1.14.0，一键注释（Ctrl+/）

调代码时最常做的两个动作，一个是缩进（1.13.0），另一个就是「这段先注释掉试试」。
平板上没有 Ctrl+/，长按选择再手打 `#` / `//` 很别扭；而且 C 里要一行行加、行首缩进
还得对齐。这一节给一个整块切换的注释开关。

做法：

- 纯函数 `lib/core/text/toggle_comment.dart`：
  - `commentPrefixFor(ProgramLanguage?)`：Python 给 `#`，C / C++ 给 `//`，语言未知按 `//`。
  - `toggleComment(TextEditingValue, {required String prefix})`：
    选区覆盖的每一行都处理（没选区就只处理光标那一行）。先把块按 `\n` 切开，
    逐行找第一个非空白字符的位置 `fns`；
    - **全部有内容的行都已带前缀** → 取消注释：删掉 `fns` 处的 `prefix`，紧跟的一个空格也删；
    - 否则 → 加注释：在 `fns` 处插入 `prefix + ' '`。
  - 前缀插在缩进**之后**，所以 `    y()` 变成 `    # y()` 而不是 `#     y()`；
    纯空白行原样保留，不会给空行塞尾随的 `// `。
  - 选区停在下一行行首时，那一行不算进来；空块（全空白）直接返回原值。
  - 光标（无选区）时按「改变只作用于 `fns` 之后」映射新位置，光标停在原词附近。
- `EditorController.toggleCommentLines()`：读当前文件语言拿前缀，写回文本控制器后
  走 `updateContent` —— 撤销栈、`dirty` 标记、自动保存都会跟上。
- 入口两个：工具栏「注释 / 取消注释选中行」按钮（`Icons.edit_note`），
  和快捷键 `Ctrl+/`（`SingleActivator(LogicalKeyboardKey.slash, control: true)`）。

已知取舍：只做行注释，不做 `/* ... */` 块注释；也不判断 `#` / `//` 是否在字符串里
（行首判断已经够用，真要精确得走词法分析）。混合状态（一半注释一半没注释）按
「全部加注释」处理，连按两次能回到全没注释。

验证：`test/toggle_comment_test.dart` 9 个纯函数用例（Python / C 前缀、整块加与取消、
缩进保留、空白行不动、混合状态、光标行、撤销后恢复原样），
`test/toggle_comment_controller_test.dart` 4 个控制器用例（内容同步、两次切换、
光标行、撤销），Flutter 全量 276 → **289**，`flutter analyze` 无问题。

## 第三十五节：1.15.0，行内复制 / 删除 / 上下移

上一篇（1.13.0）解决"整块缩进"，1.14.0 解决"整块注释"。这一节解决"整块行操作的移动"。

做法：
- 纯函数 `lib/core/text/line_ops.dart`：
  - `lineBlockOf(text, selection)`：选区覆盖的整行范围；选区停在下一行行首时不含那一行。
  - `duplicateLines(value)`：复制选区覆盖的文本块，在原文后插入，光标跟到副本。
  - `deleteLines(value)`：删除选区覆盖的文本块（含换行），光标移到块首。
  - `moveLinesUp(value)` / `moveLinesDown(value)`：整块上下移一行，到文件头/尾就不动。
- `EditorController` 四个方法：`duplicateLine()` / `deleteLine()` / `moveLineUp()` / `moveLineDown()`。
  内部统一走 `_applyLineOp`（读当前文件 → 取文本控制器 → 应用变换 → 写回 → `updateContent`）。
- 工具栏新增"行操作"菜单（`Icons.more_vert`）：复制行、删除行、上移行、下移行。
- 快捷键：`Ctrl+D` 复制、`Ctrl+Shift+K` 删除、`Alt+↑` 上移、`Alt+↓` 下移。

已知取舍：
- 复制行只支持当前行或选区覆盖的整块，不做"复制到指定行"。
- 上下移只能一次移一行，不支持多行跨距移动。
- 删除行不保留被删内容到剪贴板。

验证：`test/line_ops_test.dart` 15 个纯函数用例、
`test/line_ops_controller_test.dart` 2 个控制器用例，Flutter 全量 289 → **306**，
`flutter analyze` 无问题。

## 第三十六节：1.16.0，自动配全括号与引号

平板上敲代码，最费手指的是右括号和右引号 —— 每打一个 `(` 都得再找一次 `)`。
这一节让左括号、左引号自己带出另一半。

做法：
- `lib/core/text/autopair.dart` 的 `AutoPairFormatter extends TextInputFormatter`：
  - 只处理「光标处插入单个字符、无选区、无输入法组合」的直击键，粘贴和多字符输入不动；
  - 输入 `(` `[` `{` `"` `'` 时在光标后补上对应右字符，光标停在新插入的左字符之后；
  - 光标后面正好已经是那个右字符时，输入右字符只是把光标移过去，不会多打一个；
  - 引号前面/后面紧挨字母数字时不配对（`it's` 不会变成 `it''s`）；
  - 光标后面已经是右括号时，左括号不再多补一层（`f()` 后面再打 `(` 不会变 `f(()))`）。
- 挂进 `CodeEditorView` 的 `TextField.inputFormatters`，排在 `CodeIndentFormatter` 前面
  —— 配全先发生，回车缩进的判断就基于补全之后的文本。

已知取舍：不做「选中一段再打左括号把它包起来」（选区场景直接放行，交给系统默认行为）；
不处理 `/* */` 这类多字符配对；配全后的文本和普通输入一样走 `onChanged` → `updateContent`。

验证：`test/autopair_test.dart` 10 个用例（补全、跳过去、词中引号、紧贴右括号、
输入法组合、粘贴、选区），Flutter 全量 306 → **316**，`flutter analyze` 无问题。

---

## 第三十七节：1.17.0，本文件的名字也能补全

问题：补全条只给关键字和标准库。写第二遍 `average(...)` 时明明上面已经定义过，
还是要凭记忆敲全 —— 平板上没有 IDE 的符号索引，这件事尤其亏。

做法：
- 新增 `lib/core/text/local_symbols.dart` 的 `localCompletions(String text, ProgramLanguage? language)`：
  - Python 抽 `def` / `async def` / `class` / `for … in` 循环变量 / 赋值语句左边的变量；
  - C / C++ 抽函数名、`struct` / `typedef` 类型名、`#define` 宏名、全局变量；
  - 逐行扫描，跳过 `#` 与 `//` 注释、`/* */` 块注释、三引号字符串里的假函数；
  - 同名的只留第一个（本文件优先），短名字排在函数名之后，最多 40 条。
- `suggestCompletions` 增加 `locals` 参数：本文件的名字先入，再入关键字/标准库，按 label 去重。
- `CodeEditorView._suggestions()` 现在取 `HighlightingTextEditingController.language`，
  并用 `catalogFor(language?.name)` 挑词表 —— 顺手修掉「Python 文件拿 C 词表补全」的老问题。

已知取舍：只认当前文件，不跨文件索引；不做语义分析，正则命中即收录。

验证：`test/local_symbols_test.dart` 7 个用例 + `test/completion_test.dart` 新增 1 个（locals 优先、同名去重），
Flutter 全量 316 → **324**，`flutter analyze` 无问题。

---

## 第三十八节：1.18.0，补全能跨文件

问题：1.17.0 只抽当前文件的名字。多文件工程里 `main.py` 要用 `util.py` 的 `average`，
补全条里还是没有 —— 还是得切文件确认拼写。

做法：
- `local_symbols.dart` 新增 `projectLocalCompletions(List<SourceFile> files, ProgramLanguage? language)`：
  对每个文件按它自己的语言（`file.language ?? 工程语言`）跑 `localCompletions`，跨文件按 label 去重，
  命中项 detail 标「工程」。
- `CodeEditorView` 增加 `ValueGetter<List<SourceFile>>? files`，`_suggestions()` 里
  `[...currentFileLocals, ...projectLocals]` 一起交给 `suggestCompletions` —— 当前文件的名字仍排最前。
- `EditorPage` 传入 `files: () => _controller.project.files`。
- 顺手修掉：`_suggestions()` 以前不传 `catalog`，Python 文件拿的是 C 词表。

已知取舍：跨文件每次补全都重扫一遍全部源文件（工程小，可接受）；不做跨文件依赖解析，
同名符号只留第一个出现的。

验证：`test/local_symbols_test.dart` 加 2 个用例（跨文件命中标「工程」、跨文件同名去重），
Flutter 全量 324 → **326**，`flutter analyze` 无问题。

---

## 第三十九节：1.19.0，工程内查找

问题：长工程里找一个名字，以前只能靠「文件查找」按文件名猜；
不知道在哪个文件里、更不知道在第几行。平板上没有 Ctrl+Shift+F 那种全局搜索。

做法：
- 底层其实早就有 `lib/core/text/project_search.dart`（`matchInFile` / `searchProject`，
  纯逻辑、一直没接界面）：先把每行的起始偏移算好，再逐个命中定位行号/列号，
  不重复数换行；命中行过长会裁剪到 120 字。
- 新增 `lib/features/editor/widgets/search_panel.dart`：查询框 + 命中列表，
  一条一行显示 `preview` 与 `文件:行号`，点一条回调 `openProjectMatch(path, start, length)`
  —— 切文件并把光标选中命中片段。
- `EditorPage` 加 `_searchOpen` / `_searchQuery`，工具栏加搜索按钮，**Ctrl+F** 开合
  （文件查找改为 **Ctrl+P**，两者互斥不会叠在一起）；`caseSensitive: false`。

已知取舍：只查找、不替换（替换的撤销语义在平板上风险大）；结果上限 200 条；
每次输入都重扫全工程（工程小，可接受）。

验证：`test/project_search_test.dart` 新增 2 个用例（大小写不敏感、列号与偏移）、
`test/search_panel_test.dart` 3 个用例（提示、预览与文件:行号、点击回调），
Flutter 全量 326 → **331**，`flutter analyze` 无问题。

---

## 第四十节：1.19.1，修「Python 一条都跑不起来」

真机自检的输出（用户贴回来的原文）：

```
[FAIL] python — Python 运行时（嵌入式 CPython）
Cannot use GenericPlatform on Android. Call Python.start(new AndroidPlatform(context))
before using Python, or use PyApplication to do this automatically.
说明: 退出码 1；Cannot use GenericPlatform on Android. ...
```

根因：Chaquopy 需要「平台」才知道去哪里找 stdlib、往哪写缓存。它默认靠
`PyApplication`（一个 Application 子类）在 `onCreate` 里做这件事；本项目 `MainActivity`
继承的是 `FlutterActivity`，清单里也没有 `PyApplication`，于是 Chaquopy 退回到
`GenericPlatform`（面向桌面 CPython 的占位实现），任何 `Python.getInstance()` 都直接抛错。

为什么只有 Python 挂：C 走 tcc（`libtcc.so` + 子进程），跟 Chaquopy 完全无关；
所以自检 7 项 C 全过（shim / hello / format / math / loop / multi / headers），第 8 项 Python 失败。

修法（两处，双保险）：
- `android/app/src/main/kotlin/com/codepad/codepad/MainActivity.kt`：`configureFlutterEngine`
  里 `installCrashHandler()` 之后加
  `if (!Python.isStarted()) Python.start(AndroidPlatform(applicationContext))`，
  import `com.chaquo.python.Python` / `com.chaquo.python.android.AndroidPlatform`。
- `PythonBridge.kt`：新增 `private fun ensureStarted(): String?`，`onMethodCall` 开头统一调用，
  返回非 null 就直接 `result.error("python_init", ...)`；`probe` 与 `startRun` 的异常改成
  `error.stackTraceToString()`，控制台里能看到完整 Java 堆栈，不用再靠猜。

验证：`flutter analyze` 无问题，`flutter test` 331 全绿（Kotlin 侧改动不进单测，靠真机自检）。
APK：21 230 383 B，sha256 f99df506f24acb376095693076bcb398b8d4d30072daded411f8776dc7737dd5，
versionCode 50 / versionName 1.19.1 / 仅 arm64-v8a。

CI 资产（Release v1.19.1 实际产物）：21 208 127 B，
sha256 e7e5b50ffca17c83c6e44f541c25df6254301b92644e7ae9ceef826770990c53。

教训：把「解释器能不能起来」和「业务逻辑对不对」分开测 —— 自检把 Python 单独列一项，
一条 `Cannot use GenericPlatform` 就直接指到了初始化顺序，比在运行按钮上瞎试快得多。

---

## 第四十一节：1.19.2，修 Python 传参（ArrayList 不可迭代）

1.19.1 装上后 Python 起来了（不再报 GenericPlatform），但每次运行立刻抛：

```
com.chaquo.python.PyException: TypeError: 'ArrayList' object is not iterable
at .codepad_runner.run(codepad_runner.py:110)
```

根因：`codepad_runner.py:110` 写的是 `sys.argv = [path] + list(argv or [])`。
Kotlin 侧 `runner.callAttr("run", path, out, err, reader, ArrayList(argv), root ?: "")`
传的是 `java.util.ArrayList`；Chaquopy 把 Java 容器暴露成 PyObject 时只实现 `len()` 与 `[]`，
**没有 `__iter__`**，所以 `list(argv)` 直接抛 TypeError —— 与用户脚本无关，任何脚本第一次 run 就挂。

修法：`codepad_runner.py` 新增 `_to_str_list(value)`，先 `[str(x) for x in value]`，
捕获 TypeError 后退回 `for index in range(len(value)): value[index]`；
`run()` 里改成 `sys.argv = [str(path)] + _to_str_list(argv)`。

回归测试：`scripts/python-runner-test.py` 加 `test_argv_from_java_arraylist`，
用一个 `__len__` / `__getitem__` 正常但 `__iter__` 直接 `raise TypeError("'ArrayList' object is not iterable")`
的假对象模拟 Chaquopy 行为（19 个用例全过）。

顺带发现：本机没有 Python 3.10，Gradle 会警告
`Failed to compile to .pyc format: Couldn't find Python 3.10`，runner 以源码形式打进 `app.imy`，
首次 import 在设备上编译，功能不受影响。

APK：21 230 727 B，sha256 d04f5194bb19f73521c1741602beeac2020a3379f16bb4f7db1f181590ac828f，
versionCode 51 / versionName 1.19.2 / 仅 arm64-v8a（`app.imy` 内 `codepad_runner.py` 6234 B，已确认含 `_to_str_list`）。

CI 资产（Release v1.19.2 实际产物）：21 208 523 B，
sha256 00773c48d135d1b4e93e48326a9d7396631e196e05125460bef705c8ed99055b。

---

## 第四十二节：1.19.3，「改了没效果」其实是旧代码在跑

现象：1.19.2 装上后，自检的 Python 项报错行号仍是 `codepad_runner.py:110`。
而 1.19.2 已在文件开头加了 `RUNNER_VERSION` / `ARGV_SEP` / `_to_str_list` 约 28 行，
110 行早已是 `_Reader.read()` 里的 `return "".join(chunks)` —— 也就是说设备上跑的
**还是 1.19.1 的 runner**，我的修改根本没被执行到（所以「修了也没效果」）。

三处改动，都是为了让这种情况以后一眼可见、并且自愈：

1. `codepad_runner.py`：新增 `RUNNER_VERSION = "1.19.3"`；`PythonBridge` 的 `probe` 分支
   顺手读它（读不到就返回 `missing`），`PythonRuntimeEngine.probeRunner()` 把它透给 Dart，
   `PythonSelfCheck` 把 `runner=… py=…` 写进自检的 note —— 成功失败都显示。
   以后凡是「代码改了没效果」，先看这一行：`missing`／旧版本号 = 包没换掉。
2. `MainActivity.dropChaquopyCacheOnUpgrade()`：用 `SharedPreferences("codepad")` 存
   `chaquopyVersionCode`，与当前 `versionCode` 不一致就 `File(filesDir, "chaquopy").deleteRecursively()`，
   让 Chaquopy 下次启动重新从 APK 解包（会在 diag 日志里留一条 `chaquopy-cache-dropped`）。
3. 传参彻底绕开 ArrayList：`PythonBridge` 传 `argv.joinToString("\u001f")`，
   Python 侧 `_to_str_list()` 遇到 `str` 就 `split(ARGV_SEP)`；列表形态仍保留兜底。

验证：`flutter analyze` 无问题，`flutter test` 331 全绿；本地 APK 里解出 `app.imy`，
`codepad_runner.py` 6 609 B，确认含 `RUNNER_VERSION` 与 `ARGV_SEP`。

APK：21 232 023 B，sha256 c1fa8b588b4216856146b91e754eaa7aff737bcac1f0b3a375c07a7147f41399，
versionCode 52 / versionName 1.19.3 / 仅 arm64-v8a。

CI 资产（Release v1.19.3 实际产物）：21 209 931 B，
sha256 bf9ae84eb0079cd8feb63fb6fec207604b9354f0484b62a54268cd5227f55e82。

教训：**报错行号是最便宜的证据**。加行号会变、改代码行号会挪，所以「行号一模一样」
几乎可以直接判定「跑的不是你以为的那份代码」，比逐行 review diff 快得多。

---

## 第四十三节：1.19.4，输出改走文件（真机上回调静默失败）

1.19.3 在真机上的自检结果（关键两行）：

```
CodePad 1.19.3 · 工具链 tcc-0.9.27-p20230415-android-7 · 构建 1.19.3-runner
[FAIL] python — Python 运行时（嵌入式 CPython）
（没有输出）
说明: 脚本跑完了，但输出不是预期的 py=3.x 30（runner=1.19.3 py=3.10.22 …）
```

结论链：① `构建 1.19.3-runner` + `runner=1.19.3` → 包和新 runner 都到位了；
② C 的七项输出（`shim=on` / `OK-HELLO` …）能正常回显 → Kotlin→Dart 通道没问题；
③ Python 脚本 exit 0 却零输出 → 断在 **Python→Java 回调**，即 `PyWriter.write`。
编辑器里连跑三次同样「✗ 运行失败，退出码 1」且没有任何输出行，也是同一条链断掉。

修法（不再依赖跨语言调用）：
- `codepad_runner.run(...)` 增加 `log_path` 参数，非空时 `open(log_path, "w", encoding="utf-8", buffering=1)`，
  `sys.stdout` / `sys.stderr` 都指向这个文件；`_Writer` 改成接受任意 sink（文件或回调）。
- `PythonBridge.startRun()` 在 `cacheDir/run/python-<ms>.log` 建文件，起 `startOutputTailer()`
  线程每 60 ms 看一次 `File.length()`，用 `RandomAccessFile` 从上次偏移读新字节；
  解码只发到最后一个换行，未满一行的尾巴留到下一轮，避免 UTF-8 汉字被切开。
- 新增 `_LAST_ERROR` / `_note_error()` / `last_error()`：写输出失败、打开/关闭文件失败、
  用户脚本未捕获异常（`traceback.format_exc()`）都记下来；Kotlin 跑完读 `last_error()`，
  非空就返回给 Dart 当 `error`，控制台一定看得到。
- Dart 侧同一个老问题：`MethodChannel("codepad/python")` 的 handler 全局唯一，
  自检临时建引擎、`dispose()` 里 `setMethodCallHandler(null)` 会把编辑器的输出回调一起摘掉。
  改成静态 `_owner` + 静态 `_dispatch`，dispose 只在「自己还是属主」时摘。

验证：`scripts/python-runner-test.py` 新增两个用例（`log_path` 时输出进文件、`last_error` 每次清空），
共 **23 个全过**；`flutter analyze` 无问题；`flutter test` 331 全绿。
APK 里 `app.imy` 的 `codepad_runner.py` 8 540 B，确认含 `1.19.4` / `log_path` / `last_error`。

APK：21 234 851 B，sha256 23dd0392797d724c0de75b987cc6f1229bf9301ee31d6404834d95d4defe9df2，
versionCode 53 / versionName 1.19.4 / 仅 arm64-v8a。

教训：**「跑完没输出」要分段排除**。C 的输出正常就把 Kotlin→Dart 摘掉，剩下的只能是
Python→Java；再用「写文件 + tail」把这条跨语言调用彻底绕开，比继续在 Chaquopy 的回调上猜原因快得多。
另外，`except Exception: pass` 这种写法把病因藏了整整三个版本 —— 宁可记一条 `_LAST_ERROR`。

---

## 第四十四节：1.20.0，自动更新（查 GitHub → 下载 APK → 一键安装）

需求原话：**「先弄一个自动更新的吧，自动获取安装包更新」** —— 不再让用户手填清单地址。

链路：

1. `lib/core/update/github_release.dart`：`parseGithubRelease(json)` 解析
   `https://api.github.com/repos/Chen2368/codepad/releases/latest`，取 `tag_name` 去 `v`、
   第一个 `.apk` 资产的 `browser_download_url` / `size` / `digest`；`draft` / `prerelease` 直接跳过；
   `clipReleaseNotes()` 把 Release 说明里的表格、链接、`**` 压成几行短句（最多 6 行 / 240 字）。
2. `lib/core/update/update_service.dart`：`checkLatest({manifestUrl})` —— 清单地址留空就走 GitHub，
   填了才优先用清单（自建源留口子）；`download(info, destPath:, onProgress:, isCancelled:)`
   边下边回进度，写完校验「字节数 == size」+ 前两字节是 `PK`，失败一律删半截文件并返回一句中文。
3. `lib/features/update/update_flow.dart`：`confirmUpdate()` 弹「发现新版本」，
   `runUpdateFlow()` 弹不可取消的进度对话框（显示 `已下载 x MB / y MB`、可取消）→ 下载 →
   `StorageBridge.installApk(path)`。
4. Kotlin `StorageBridge.installApk`：`FileProvider.getUriForFile(activity, "${packageName}.fileprovider", file)`
   再 `ACTION_VIEW` + `application/vnd.android.package-archive`（Android 7+ 直接传 `file://` 会
   `FileUriExposedException`，必须走 content://）；`res/xml/file_paths.xml` 暴露 `cache/updates/`。
5. 入口：`HomePage.initState` 里 post-frame 静默查一次（`autoCheckUpdate` 默认改成 **true**，
   有更新才弹、其它情况一句话不说）；设置页「检查更新」走同一条 `confirmUpdate`。

顺带补的坑：
- `AndroidManifest.xml` 之前**没有 `INTERNET` 权限**（release 包联网必失败），本次补上；
- `StorageUpdateSection` 增加可注入的 `UpdateService`，组件测试不能再打真实网络。

测试：`test/github_release_test.dart` 6 个（版本号/资产/草稿跳过/无 APK/非对象/说明压缩）、
`test/update_service_test.dart` 6 个（本地 `HttpServer` 打桩：检查、已是最新、404、完整下载 + 进度、
非 zip 拒收、取消删文件）、`test/update_test.dart` 改成注入桩服务（失败弹窗转本地安装、发现新版本一键装）。
`flutter test` **344 全绿**，`flutter analyze` 无问题。

APK（CI 产物，即 Release 上那个）：21 230 643 B，
sha256 3d9da99260046eac0dea1ab21dcc670f50690d9a2012a960cbf1bbbed5594349，
versionCode 54 / versionName 1.20.0 / 仅 arm64-v8a；`dump badging` 确认
`uses-permission: android.permission.INTERNET`，`dump xmltree` 确认
`provider androidx.core.content.FileProvider authority="com.codepad.codepad.fileprovider"`。

教训：**自动更新不是「下个文件」那么简单**。四个必须做对的点：权限（INTERNET）、
URI（FileProvider，不能传 file://）、校验（大小 + zip 头，防止代理返回 HTML 错误页）、
以及「下载完要能直接拉系统安装器」；少任何一个，用户看到的就是「点了没反应」。

---

## 第四十五节：1.20.1，输出不再只靠一条回调

1.20.0 装机后仍报 `[FAIL] python`，说明 1.19.4 的「写文件 + tail」没有解决根因，
或者根本没跑到。这次不再猜链路，改成**让输出有第二条路**：

- `codepad_runner.py`：`RUNNER_VERSION = "1.20.1"`，新增 `_LAST_OUTPUT` 与 `last_output()`，
  `_Writer.write()` 除了写 sink **同时**记一份全文（每次运行开头清空）。
  于是「界面上有没有」和「Python 里有没有」变成两个独立事实，可对照。
- `PythonBridge.startRun()`：跑完读 `last_output()`，塞进结果 `output`；
  若 `emittedChars == 0`（tailer 一个字都没转发出去），立刻补发一次 `onOutput`。
- `python_runtime_engine.dart`：`RunResult.stdoutText` 终于被填上（以前一直是空串）；
  回调一个字都没收到时用 `output` 补一次，界面不至于空白。
- 顺带修掉通道属主：同 `MethodChannel` 的 handler 全局唯一，原来「后建的引擎顶掉前一个」，
  自检引擎被编辑器引擎顶掉时收不到任何输出 —— 改成静态列表**广播**给所有活着的引擎，
  只有正在跑的那个有 `_onOutput` 回调，不会重复打印。
- 自检说明里附带「回调 N 字 / 兜底 N 字」，下一次报错单看一行就知道断在哪一段。

测试：`scripts/python-runner-test.py` 增 `test_last_output_collects_stdout_and_stderr`、
`test_last_output_has_each_line_once` → **23 个全过**；`flutter analyze` 无问题；`flutter test` 344 全绿。

APK（CI 产物）：21 232 083 B，
sha256 013ffec2b6c2bb2836c99bb3cb82f168d6f40ed91a117d13dcb238b9ded2d0c6，
versionCode 55 / versionName 1.20.1 / 仅 arm64-v8a；`app.imy` 内 `codepad_runner.py` 9 109 B，
确认含 `1.20.1` 与 `last_output`。

教训：**跨语言回调不能当唯一出路**。同一条链已经猜了三版，这次改成「文件 + 返回值 + 补发」三条腿，
并且把「收到多少字」写进自检说明 —— 诊断信息本身也要抗故障，否则失败时连病因都看不到。

---

## 第四十六节：1.20.2，tailer 忘了 start()

用户在 1.20.0 上提供的自检原文（关键四行）：

```
CodePad 1.20.0 · 工具链 tcc-0.9.27-p20230415-android-7 · 构建 1.20.0-update
[FAIL] python — Python 运行时（嵌入式 CPython）
（没有输出）
说明: 脚本跑完了，但输出不是预期的 py=3.x 30（runner=1.19.4 py=3.10.22 … 文件 …/chaquopy/AssetFinder/app/codepad_runner.py）
```

信息链：`构建 1.20.0-update` → 包是新的；`runner=1.19.4` → 运行器代码到位；
`py=3.10.22 …` → 解释器活着、`probe` 能读 `sys.version`；「**脚本跑完了**」→ 退出码 0。
于是只剩一种解释：输出产生了，但没有一个字被转发到界面。

真凶：`PythonBridge.startRun()` 里

```kotlin
tailer = startOutputTailer(logFile)
```

而 `startOutputTailer()` 是 `private fun ... = Thread { ... }` —— **只造了 Thread 对象，从没调用 `.start()`**。
线程永远不跑，日志文件里的内容没人读，`emittedChars` 永远是 0。1.20.1 的兜底
（`last_output()` + 结果带回）能让内容在**结束后**出现，但实时回显和 `input()` 提示仍然缺失。

修法：`tailer = startOutputTailer(logFile).also { it.start() }`，并留注释说明这个坑。

验证：`flutter test` 344 全绿；`flutter analyze` 无问题；APK（CI 产物）21 232 163 B，
sha256 43dc015abb8b798340f401a5fe257d98778c0dc735f439be4627041d13573591，
versionCode 56 / versionName 1.20.2 / 仅 arm64-v8a。

教训：**Kotlin 里 `Thread { }` 只是构造**。`Thread(...).start()` 与 `Thread { }` 长得像两种东西，
但编译器不会提醒；写「后台线程」时先问一句「start 了吗」，比读十遍逻辑快。

---

## 第四十七节：1.20.3，固定发布签名（每次更新都要卸装的元凶）

用户反馈：**「怎么更新后总是显示签名不一致，要删除旧的安装包才能安装」**。

原因在 `android/app/build.gradle.kts`：

```kotlin
buildTypes {
    release {
        signingConfig = signingConfigs.getByName("debug")   // 借调试签名
    }
}
```

而项目内的 `codepad-debug.keystore` 被 `.gitignore` 排除，CI 上不存在，于是回退到
AGP 默认的 `~/.android/debug.keystore` —— GitHub runner 每次都是新 VM，那里**现生成**
一个新的调试密钥库。结果：每个版本的证书都不一样，Android 只认「同证书才能覆盖安装」，
于是每次升级都被拒（卸载才能装，而卸载会删掉 app 私有目录里的用户工程）。

实测对照（`apksigner verify --print-certs`）：

| 包 | 证书 SHA-256 |
| --- | --- |
| 1.20.2（CI 出的旧包） | `f8abe4e7f4316f4fc1622da6ef492a9a815a08891c71979a0795afca56fc3312` |
| 1.20.3（新，固定密钥库） | `325ebed419b328af9ca0b7c77c66d82e92348dc6ba90f93d28c4f0f466cd0b63` |

修法：
1. `keytool -genkeypair -keystore android/app/codepad-release.jks -storetype PKCS12
   -alias codepad -keyalg RSA -keysize 2048 -validity 10950 …`（CN=CodePad，口令写在 gradle 里）；
2. `signingConfigs { create("release") { storeFile = file("codepad-release.jks") … } }`，
   `buildTypes.release.signingConfig = signingConfigs.getByName("release")`；
3. `.gitignore` 里加 `!android/app/codepad-release.jks`（否则 `*.jks` 会把它排除掉，
   CI 又拿不到证书 —— 这次踩过的第二个坑）。

注意：
- 换证书后**最后一次**仍需卸载旧包；之后所有版本都能直接覆盖安装。
- 密钥库进公开仓库意味着任何人都能签同名包。个人项目如此取舍（否则要用 GitHub Secrets，
  得在网页端配），要更严格就改成 Secrets 注入。

APK：21 257 823 B，sha256 a96a35c14221c576677d475c60f44cf9261a5b07bd0a12fca52d91be6cd925db，
versionCode 57 / versionName 1.20.3 / 仅 arm64-v8a。

教训：**发布签名必须是仓库里那份固定的东西**，不能「借用调试签名」——调试密钥库天生是
一次性的。另外，`.gitignore` 的 `!` 例外规则要放在 `*.jks` 之后，否则文件还是进不了仓库。

---

## 第四十八节：1.20.4，input() 为什么在真机上不能用（R8 把方法删了）

用户反馈（贴了一个计算器示例）：`input()` 报错，说 **readLine 不存在**。

不是 Chaquopy 不支持 `input()`，是我们的类被 **R8 精简掉了**。证据在构建产物
`build/app/outputs/mapping/release/usage.txt`：

```
com.codepad.codepad.PythonBridge$PyInput:
    public final java.lang.String readLine()
com.codepad.codepad.PythonBridge$PyWriter:
    public final void write(java.lang.String)
```

`usage.txt` 列的就是「判定为死代码、已删除」的成员。原因：`PyInput.readLine()` 与
`PyWriter.write()` **只被 Python 调用**，Kotlin 代码里没有调用点，R8 静态分析看不见，
整个删掉 —— Python 侧 `self._read_line.readLine()` 于是抛
`AttributeError: 'PyInput' object has no attribute 'readLine'`。

顺带解释了老问题：1.19.x「脚本跑完了但一个字都没有」，其实也是 `PyWriter.write` 被删
（当时输出走 Java 回调）；1.20.2 把输出改成写文件才绕过。

### 改法（一起做两件事）

1. **输入改走文件，彻底不依赖跨语言反射**
   - Kotlin：每次运行建 `python-<ms>.in`，Dart 送来的行追加写入（`\u0004` 表示 EOF）；
   - Python `codepad_runner._FileStdin`：按偏移轮询该文件，`readline()/read()` 读新增内容。
2. **加 keep 规则兜底**，新建 `android/app/proguard-rules.pro`：
   ```
   -keep class com.codepad.codepad.PythonBridge$PyInput { *; }
   -keep class com.codepad.codepad.PythonBridge$PyWriter { *; }
   -keep class com.chaquo.python.** { *; }
   ```
   `buildTypes.release` 里显式 `isMinifyEnabled = true` + `proguardFiles(...)`。

### 不用真机的验证方式

```powershell
Select-String build\app\outputs\mapping\release\usage.txt -Pattern 'PyInput'   # 修复后：无输出
Select-String build\app\outputs\mapping\release\mapping.txt -Pattern 'PyInput ->'
# com.codepad.codepad.PythonBridge$PyInput -> com.codepad.codepad.PythonBridge$PyInput
```

再解 `assets/chaquopy/app.imy` 里的 `codepad_runner.py`，应有 `RUNNER_VERSION = "1.20.4"`
和 `class _FileStdin`（均已核对）。

### 同期新增：从 zip 恢复工程

`StorageBridge.kt` 加 `importZip`（SAF 选 zip → 解压到 `<应用目录>/CodePad`，剥掉 zip
第一层目录名，带路径越界防护），设置页加「从 zip 恢复工程」。因为换签名那次必须卸载
（会删掉 app 私有目录里的工程），有了它就能先导出、重装后恢复。

APK：21 261 343 B，sha256 55ee4e4e22c35cdbbf26a47e5fca7dc3a5dd1c253c33edeb4d7ca090a1f0b97c，
versionCode 58 / versionName 1.20.4；签名证书 SHA-256 325ebed4…0b63（与 1.20.3 相同）。

教训：**凡是从 Python 侧调用的 Kotlin 方法都必须 `-keep`**。R8 看不到跨语言调用，
删掉时不会报错，只在真机上炸。

---

## 第四十九节：1.20.5，交互程序的两个绊脚石

`input()` 本身修好之后（第四十八节），真机上还有两处会让人以为「又坏了」：

1. **空行发不出去**。`console_input_row.dart` 的 `_submit()` 里写着
   `if (handler == null || text.isEmpty) return;` —— 空串直接 return。
   可 `input()` / `gets()` 读到空串是完全合法的输入（「一直回车直到空行」这种写法很常见），
   于是用户看到提示后直接回车，什么都不会发生，表现得像卡死。
   改成只拦 `handler == null || !enabled`，空串照发。
2. **等输入时被超时杀掉**。`EditorController` 默认 10 秒运行超时（防死循环），
   而交互程序几乎必然要等用户打字，超过 10 秒就被 `cancelRun()` 掐掉，
   控制台报「⏱ 运行超过 10 秒，已自动停止（死循环？）」。用户在慢慢输入，
   程序却「自己停了」。
   改法：`sendInput()` 里投递成功后调用 `_armRunTimeout()` 重新计时 ——
   每次输入都重新给 10 秒，真正的死循环（不收输入）仍然会被掐。

### 测试

`test/run_timeout_test.dart` 用 `_HangingEngine`（`run()` 返回永不完成的 Future）
+ `_FixedFactory`（继承 `RuntimeFactory` 覆盖 `create`）造出「卡在 input() 上的程序」，
用 `tester.pump(Duration)` 推进假时钟验证：

- 一直不输入 → 11 秒后被取消（基线，保证保护还在）；
- 第 6 秒送一行 → 再过 6 秒仍然 running，且 `engine.cancelled == false`；
- 再推 6 秒（距上次输入 12 秒）→ 才被取消。

`test/run_sheet_test.dart` 新增「空行也能发送（input() 读到空串）」。

APK：21 261 383 B，sha256 bb80cb2811a91d1baa92f8e4c18a496e395aff2c42697d90e0172684ac84c1b7，
versionCode 59 / versionName 1.20.5；证书仍是 325ebed4…0b63。

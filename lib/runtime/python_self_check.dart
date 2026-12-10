import 'dart:io';


import '../data/models/run_result.dart';
import '../data/models/source_file.dart';
import 'python_runtime_engine.dart';
import 'toolchain_self_check.dart';

/// Python 自检：跑一个小脚本，确认嵌入的 CPython 真的能执行。
///
/// 与 C 的自检分开：C 走 tcc 子进程，Python 走 Chaquopy 进程内线程，
/// 两条链路出问题的地方完全不同，混在一起会互相掩盖。
class PythonSelfCheck {
  PythonSelfCheck({required this.workRoot, this.engine});

  final Directory workRoot;

  /// 测试可注入。
  final PythonRuntimeEngine? engine;

  static const SourceFile probe = SourceFile(
    path: 'python_check.py',
    content: 'import sys\n'
        'nums = [i * i for i in range(5)]\n'
        'print("py=" + sys.version_info.major.__str__() + '
        '"." + sys.version_info.minor.__str__(), sum(nums))\n',
  );

  Future<SelfCheckResult> run() async {
    
    final StringBuffer buffer = StringBuffer();
    final PythonRuntimeEngine runner =
        engine ?? PythonRuntimeEngine(workDir: workRoot);

    // 先问原生侧要版本信息：Python 版本 + 设备上真正在跑的 runner 版本。
    // 后者是判断「包有没有换掉」的唯一可靠信号。
    final Map<String, String> probeInfo = await runner.probeRunner();
    final String runnerVersion = probeInfo['runner'] ?? '?';
    final StringBuffer tagBuffer = StringBuffer(
      'runner=$runnerVersion py=${probeInfo['version'] ?? '?'}',
    );
    if (runnerVersion != kExpectedRunnerVersion) {
      tagBuffer.write(' 期望 $kExpectedRunnerVersion');
    }
    final String runnerFile = probeInfo['runnerFile'] ?? '';
    if (runnerFile.isNotEmpty && runnerFile != '?') {
      tagBuffer.write(' 文件 $runnerFile');
    }
    final String runnerTag = tagBuffer.toString();

    try {
      final RunResult result = await runner.run(
        probe,
        onOutput: buffer.write,
      );


      // 优先用回调收到的内容；一个字节都没收到时退回结果里带回的输出
      // （`RunResult.stdoutText` 由原生侧的 last_output() 兜底）。
      final String captured = result.stdoutText.trim();
      final String output = buffer.toString().trim().isNotEmpty
          ? buffer.toString().trim()
          : captured;
      // 期望形如：py=3.10 30
      final bool passed = result.status == RunStatus.success &&
          RegExp(r'^py=\d+\.\d+ 30$', multiLine: true).hasMatch(output);

      return SelfCheckResult(
        name: 'python',
        description: 'Python 运行时（嵌入式 CPython）',
        passed: passed,
        output: output.isEmpty ? '（没有输出）' : output,
        // 说明里带上「回调收到多少 / 兜底带回多少」，下次出问题一眼能分清是
        // 「没产生输出」还是「产生了但送不到界面」。
        note: passed
            ? runnerTag
            : result.status == RunStatus.success
                ? '脚本跑完了，但输出不是预期的 py=3.x 30（$runnerTag；回调 ${buffer.length} 字，兜底 ${captured.length} 字）'
                : '退出码 ${result.exitCode}；$runnerTag；回调 ${buffer.length} 字，兜底 ${captured.length} 字；${result.stderrText}',
      );
    } on Object catch (error) {

      return SelfCheckResult(
        name: 'python',
        description: 'Python 运行时（嵌入式 CPython）',
        passed: false,
        output: buffer.toString().trim().isEmpty ? '（没有输出）' : buffer.toString().trim(),
        note: '运行失败：$error（$runnerTag）',
      );
    } finally {
      if (engine == null) {
        runner.dispose();
      }
    }
  }
}

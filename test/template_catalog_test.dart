import 'package:codepad/data/models/program_language.dart';
import 'package:codepad/data/models/project.dart';
import 'package:codepad/data/models/source_file.dart';
import 'package:codepad/features/templates/template_catalog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('高数示例工程', () {
    test('提供两个可直接运行的 C 工程', () {
      final List<Project> samples = TemplateCatalog.calculusProjects();

      expect(samples, hasLength(2));
      expect(
        samples.map((Project p) => p.id).toSet(),
        <String>{'demo-c-quadrature', 'demo-c-taylor'},
      );
      for (final Project project in samples) {
        expect(project.language, ProgramLanguage.c);
        expect(project.files, isNotEmpty);
      }
    });

    test('每个示例都只有一个带 main 的 .c 文件', () {
      for (final Project project in TemplateCatalog.calculusProjects()) {
        final Iterable<SourceFile> withMain = project.files.where(
          (SourceFile file) =>
              file.path.endsWith('.c') && file.content.contains('int main('),
        );
        expect(withMain, hasLength(1), reason: '${project.name} 应当只有一个入口');
      }
    });

    test('数值积分示例用到了 math.h，并打印误差', () {
      final Project project = TemplateCatalog.calculusProjects().first;
      final String source = project.files.single.content;

      expect(source, contains('#include <math.h>'));
      expect(source, contains('simpson'));
      expect(source, contains('fabs('));
    });

    test('示例 id 与首次启动的示例工程不冲突', () {
      final Set<String> seeded = <String>{
        for (final Project project in TemplateCatalog.demoProjects()) project.id,
      };
      for (final Project project in TemplateCatalog.calculusProjects()) {
        expect(seeded.contains(project.id), isFalse);
      }
    });
  });

  group('Python 示例', () {
    Project pythonProject() => TemplateCatalog.demoProjects()
        .firstWhere((Project p) => p.language == ProgramLanguage.python);

    test('Python 入门里带一个 input() 交互示例', () {
      final Project project = pythonProject();
      final SourceFile demo = project.files
          .firstWhere((SourceFile f) => f.path == 'input.py');

      expect(demo.content, contains('input('));
      // 交互示例要能读到「空行结束」，否则用户只能靠点停止退出
      expect(demo.content, contains('break'));
      expect(project.files.map((SourceFile f) => f.path), contains('stats.py'));
    });

    test('Python 示例覆盖类、异常、函数进阶，且都不依赖输入', () {
      final Project project = pythonProject();
      final List<String> paths =
          project.files.map((SourceFile f) => f.path).toList();

      expect(paths, containsAll(<String>[
        'class.py',
        'errors.py',
        'funcs.py',
      ]));

      for (final SourceFile file in project.files) {
        if (file.path == 'input.py') {
          continue; // 唯一一个设计上就要读输入的示例
        }
        expect(file.content, isNot(contains('input(')),
            reason: '${file.path} 不该等用户输入，否则示例跑不完');
      }
    });

    test('Python 示例演示跨文件 import（util.py + multi.py）', () {
      final Project project = pythonProject();
      final Map<String, SourceFile> files = <String, SourceFile>{
        for (final SourceFile file in project.files) file.path: file,
      };

      expect(files.keys, containsAll(<String>['util.py', 'multi.py']));
      final String multi = files['multi.py']!.content;
      expect(multi, contains('import util'));
      expect(multi, contains('from util import'));
      expect(multi, contains('as u'));

      final String util = files['util.py']!.content;
      expect(util, contains('def average('));
      expect(util, contains('__name__ == "__main__"'));
    });

    test('Python 示例都不含 C 的痕迹（#include / printf）', () {
      for (final SourceFile file in pythonProject().files) {
        expect(file.path.endsWith('.py'), isTrue);
        expect(file.content, isNot(contains('#include')));
        expect(file.content, isNot(contains('printf(')));
      }
    });
  });
}

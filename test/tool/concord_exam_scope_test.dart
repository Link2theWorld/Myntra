import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

YamlMap _workflow(String name) =>
    loadYaml(File('.github/workflows/$name').readAsStringSync()) as YamlMap;

final _guarded = File('tool/e2e/guard_paths.txt').readAsLinesSync();

bool _holds(Iterable<String> paths, String file) =>
    paths.any((path) => file == path || file.startsWith('$path/'));

bool _matches(String pattern, String file) => switch (pattern.split('*')) {
  [final start, ''] => file.startsWith(start) && !file.endsWith('/**'),
  _ => pattern == file,
};

void main() {
  test('the exam runs for every file the block is made of', () {
    final push =
        (_workflow('concord.yaml')['on'] as YamlMap)['push'] as YamlMap;
    final watched = (push['paths'] as YamlList).cast<String>();

    for (final path in _guarded) {
      // A submodule is one entry of its commit, however many files it holds.
      final folder = path != 'concord' && Directory(path).existsSync();
      expect(
        FileSystemEntity.typeSync(path),
        isNot(FileSystemEntityType.notFound),
        reason: '$path is gone; take it off guard_paths.txt',
      );
      final wanted = folder ? '$path/**' : path;
      expect(
        watched.any((pattern) => _matches(pattern, wanted)),
        isTrue,
        reason: 'concord.yaml does not run for $wanted',
      );
    }
  });

  test('no file starts, stops or opens the block outside that list', () {
    final touches = RegExp(
      r'\b(startListener|stopListener|setupConfig|getGuardStatus'
      r'|helperClient|coreGuard[A-Z]\w*)\b',
    );
    final strays = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          if (!file.path.contains('generated'))
            if (touches.hasMatch(file.readAsStringSync()))
              if (!_holds(_guarded, file.uri.path)) file.path,
    ];

    expect(strays, isEmpty, reason: 'add them to guard_paths.txt');
  });

  test('a run of a few moments cannot stand for a whole tier', () {
    final workflow = _workflow('concord.yaml');
    final report = (workflow['jobs'] as YamlMap)['report'] as YamlMap;
    final pass = (report['steps'] as YamlList).cast<YamlMap>().singleWhere(
      (step) => '${step['with']}'.contains('exam-pass-'),
    );

    expect(pass['if'], "inputs.moments == ''");
    expect(workflow['run-name'], contains('Only {0}'));
  });
}

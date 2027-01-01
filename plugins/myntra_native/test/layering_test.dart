import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _parts = [
  'channel',
  'diagnostics',
  'helper',
  'icons',
  'launch',
  'network',
  'proxy',
  'shortcuts',
  'tray',
  'window',
];

Iterable<File> _files(String folder, String ending) =>
    Directory(folder).existsSync()
    ? Directory(folder)
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith(ending))
    : const [];

String _slashed(String path) => path.replaceAll(r'\', '/');

/// The paths below the crate that a file of Rust uses, two names deep.
Iterable<String> rustUses(String source) sync* {
  final code = source.replaceAll(RegExp('//[^\n]*'), '');
  for (final match in RegExp(
    r'\bcrate\s*::\s*(\{|\w+(?:\s*::\s*\w+)?)',
  ).allMatches(code)) {
    if (match[1] != '{') {
      yield match[1]!.replaceAll(RegExp(r'\s'), '');
      continue;
    }
    for (final name in _names(code, match.end)) {
      yield name;
    }
  }
}

/// The top names of the group that is open at [start].
Iterable<String> _names(String code, int start) sync* {
  int depth = 1;
  int from = start;
  for (int at = start; depth > 0; at++) {
    final isEnd = code[at] == '}' && --depth == 0;
    if (code[at] == '{') {
      depth++;
    }
    if (isEnd || (code[at] == ',' && depth == 1)) {
      final name = RegExp(
        r'\w+(?:::\w+)?',
      ).firstMatch(code.substring(from, at));
      if (name != null) {
        yield name[0]!;
      }
      from = at + 1;
    }
  }
}

Iterable<String> dartUses(String source) => RegExp(
  '^(?:import|export) \'([^\']+)\'',
  multiLine: true,
).allMatches(source).map((match) => match[1]!);

void main() {
  test('reads what a file uses', () {
    expect(
      rustUses('''
use crate::api::tray::{TrayRow, TrayPlace};
use crate::{
    base::{Failure, main_thread::post},
    window,
};
// crate::proxy is left alone
crate::icons::find();
'''),
      ['api::tray', 'base', 'window', 'icons::find'],
    );
  });

  for (final part in _parts) {
    test('$part knows no other part', () {
      final wrong = [
        for (final file in _files('rust/src/$part', '.rs'))
          for (final use in rustUses(file.readAsStringSync()))
            if (!_isAllowed(use, part)) '${file.path} uses $use',
        for (final file in _files('rust/src/$part', '.rs'))
          for (final other in _parts)
            if (other != part && _climbsTo(file, other))
              '${file.path} climbs to $other',
        for (final side in ['api', 'real', 'fake'])
          for (final file in [File('lib/src/$side/$part.dart')])
            if (file.existsSync())
              for (final use in dartUses(file.readAsStringSync()))
                if (_dartPart(use) case final other? when other != part)
                  '${file.path} uses $use',
      ];
      expect(wrong, isEmpty);
    });
  }

  test('what the parts share knows none of them', () {
    final wrong = [
      for (final file in _files('rust/src/base', '.rs'))
        for (final use in rustUses(file.readAsStringSync()))
          if (!use.startsWith('base') && use != 'api::common')
            '${file.path} uses $use',
    ];
    expect(wrong, isEmpty);
  });

  test('the interface only forwards', () {
    final wrong = [
      for (final file in _files('rust/src/api', '.rs'))
        for (final use in rustUses(file.readAsStringSync()))
          if (!{
            ..._parts.where((part) => file.path.endsWith('$part.rs')),
            'api',
            'base',
            'frb_generated',
            'start',
          }.contains(use.split('::').first))
            '${file.path} uses $use',
    ];
    expect(wrong, isEmpty);
  });

  test('the rules of a part know nothing else of the app', () {
    final app = Directory('../../lib/desktop');
    final wrong = <String>[];
    for (final part in _parts) {
      for (final file in _files('${app.path}/$part', '.dart')) {
        for (final use in dartUses(file.readAsStringSync())) {
          final own = 'package:fl_clash/desktop/$part/';
          final isOwn =
              use.startsWith(own) ||
              (!use.contains(':') && !_leaves(file.path, use, part));
          final isOther =
              use.startsWith('dart:') ||
              (use.startsWith('package:') &&
                  !use.startsWith('package:fl_clash/') &&
                  !use.startsWith('package:myntra_native/src/'));
          if (!isOwn && !isOther) {
            wrong.add('${file.path} uses $use');
          }
        }
      }
    }
    expect(wrong, isEmpty);
  });

  test('nobody outside looks behind the public files', () {
    final wrong = [
      for (final folder in ['../../lib', '../../test', 'stage/lib'])
        for (final file in _files(folder, '.dart'))
          if (file.readAsStringSync().contains('package:myntra_native/src/'))
            file.path,
    ];
    expect(wrong, isEmpty);
  });
}

/// By `super`, which from the files of a part also reaches the top of the crate.
bool _climbsTo(File file, String other) {
  final path = _slashed(file.path).split('/');
  final depth = path.length - (path.last == 'mod.rs' ? 3 : 2);
  return RegExp(
    '(?<!super::)(?:super::){$depth}$other\\b',
  ).hasMatch(file.readAsStringSync());
}

bool _isAllowed(String use, String part) {
  final names = use.split('::');
  return switch (names.first) {
    'base' || 'wiring' => true,
    'api' => names.length > 1 && {'common', part}.contains(names[1]),
    final first => first == part,
  };
}

/// The part that a file next to or below this one belongs to.
String? _dartPart(String use) {
  final name = use.split('/').last.replaceAll('.dart', '');
  return use.contains('bridge/') || !use.startsWith('package:')
      ? (_parts.contains(name) ? name : null)
      : null;
}

bool _leaves(String from, String use, String part) {
  final folder = Uri.parse(_slashed(from)).resolve(use).toString();
  return !folder.contains('lib/desktop/$part/');
}

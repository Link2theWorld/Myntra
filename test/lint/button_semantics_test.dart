import 'dart:io';

import 'package:test/test.dart';

import 'sources.dart';

final _semantics = RegExp(r'\bSemantics\(');

/// What is given at [start], without what is inside brackets there.
String _argumentsAt(String source, int start) {
  final arguments = StringBuffer();
  for (var depth = 1, index = start; depth > 0; index++) {
    final char = source[index];
    if ('([{'.contains(char)) depth++;
    if (')]}'.contains(char)) depth--;
    if (depth == 1) arguments.write(char);
  }
  return '$arguments';
}

void main() {
  test('a button that speaks for its child can be pressed', () {
    final unpressable = <String>[];
    for (final file in sourceEntities().whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final source = file.readAsStringSync();
      for (final match in _semantics.allMatches(source)) {
        final arguments = _argumentsAt(source, match.end);
        if (!arguments.contains('button:') ||
            !arguments.contains('excludeSemantics: true') ||
            arguments.contains('onTap:')) {
          continue;
        }
        final line = '\n'.allMatches(source.substring(0, match.start)).length;
        unpressable.add(
          '${file.path}:${line + 1} — excludeSemantics drops the tap of the '
          'child, so a screen reader names a button it cannot press. Pass '
          'onTap as well.',
        );
      }
    }
    expect(unpressable, isEmpty, reason: unpressable.join('\n'));
  });
}

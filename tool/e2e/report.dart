import 'dart:convert';
import 'dart:io';

import 'exam/card.dart';

/// `report <title> <tiers or moments asked, or nothing> <file of rows>...`
/// prints one card.
Future<void> main(List<String> args) async {
  final [title, names, ...files] = args;
  final asked = {
    for (final name in names.split(','))
      if (name.trim().isNotEmpty) name.trim(),
  };
  final rows = [
    for (final file in files)
      for (final line in await File(file).readAsLines())
        if (line.isNotEmpty)
          Row.fromJson(jsonDecode(line) as Map<String, Object?>),
  ];
  stdout.write(renderCard(rows, title: title, asked: asked));
  final short = [
    for (final system in systems.keys)
      ...missing(rows, system: system, asked: asked),
  ];
  await stdout.flush();
  final failed = rows.isEmpty || rows.any((row) => row.turnsRed);
  exit(short.isEmpty && !failed ? 0 : 1);
}

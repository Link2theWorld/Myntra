import 'dart:convert';
import 'dart:io';

import 'exam/card.dart';
import 'exam/roster.dart';

/// `report <title> <tiers, or nothing> <file of rows>...` prints one card.
Future<void> main(List<String> args) async {
  final [title, tierNames, ...files] = args;
  final tiers = {
    for (final name in tierNames.split(','))
      if (name.isNotEmpty) Tier.values.byName(name),
  };
  final rows = [
    for (final file in files)
      for (final line in await File(file).readAsLines())
        if (line.isNotEmpty)
          Row.fromJson(jsonDecode(line) as Map<String, Object?>),
  ];
  stdout.write(renderCard(rows, title: title, tiers: tiers));
  final short = [
    for (final system in systems.keys)
      ...missing(rows, system: system, tiers: tiers),
  ];
  await stdout.flush();
  final failed = rows.isEmpty || rows.any((row) => row.turnsRed);
  exit(short.isEmpty && !failed ? 0 : 1);
}

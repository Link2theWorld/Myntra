import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'drive/package_drive.dart';
import 'exam/exam.dart';
import 'exam/machine.dart';
import 'exam/node.dart';
import 'exam/probe.dart';
import 'exam/roster.dart';
import 'moments/package_moments.dart';

/// `package_exam <dmg or setup.exe>` sits the release moments, with
/// `CONCORD_E2E_LOG` and `CONCORD_E2E_ROWS` as in `main_concord.dart`. It uses
/// no Flutter, so that `dart compile exe` builds it.
Future<void> main(List<String> args) async {
  final env = Platform.environment;
  if (!isThrowaway(env)) {
    stderr.writeln('This exam takes over the network: CI or a VM only.');
    exit(64);
  }
  final log = File(env['CONCORD_E2E_LOG']!).openWrite(mode: FileMode.append);
  void say(String line) {
    final stamped = '[${(Clock.now / 1000).toStringAsFixed(1)}] $line';
    log.writeln(stamped);
    stdout.writeln(stamped);
  }

  Machine.log = say;
  final system = Platform.operatingSystem;
  final entries = [
    for (final id in packageMoments.keys)
      if (entryOf(id).on(system) != null) entryOf(id),
  ];
  final adapter = await Machine.adapter();
  await Machine.addIpv6(adapter);
  final a = await Node.open('A');
  final b = await Node.open('B');
  final exam = Exam(
    drive: PackageDrive(File(args.single).absolute.path, a, b),
    adapter: adapter,
    a: a,
    b: b,
    say: say,
  );
  await exam.open();
  for (final entry in entries) {
    await exam.sit(entry, packageMoments[entry.id]!);
  }
  await exam.drive.close();
  await Machine.removeIpv6(adapter);
  final rows = await exam.close();
  final card = File(env['CONCORD_E2E_ROWS']!).openWrite(mode: FileMode.append);
  for (final row in rows) {
    card.writeln(jsonEncode(row.toJson()));
    final answers = row.answers.map((answer) => answer.text).join(' / ');
    final sign = row.passed ? 'PASS' : (row.turnsRed ? 'FAIL' : 'OWED');
    say('$sign ${row.entry.id}: $answers ${row.problems}');
  }
  await card.close();
  final passed =
      rows.length == entries.length && !rows.any((row) => row.turnsRed);
  await log.close();
  exit(passed ? 0 : 1);
}

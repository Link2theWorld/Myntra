import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/core/desktop/concord.dart';
import 'package:fl_clash/core/desktop/concord_check.dart';
import 'package:flutter/widgets.dart';
import 'package:rust_api/rust_api.dart';

import 'drive/app_drive.dart';
import 'drive/core_drive.dart';
import 'exam/exam.dart';
import 'exam/machine.dart';
import 'exam/node.dart';
import 'exam/probe.dart';
import 'exam/roster.dart';
import 'moments/moments.dart';
import 'moments/restart.dart';

/// Only a blind examiner is worth another try.
const _passed = 0;
const _failed = 1;
const _unfinished = 2;
const _blind = 3;
const _refused = 64;

/// Sits the moments this machine drew, and takes over its network to do so.
/// `CONCORD_E2E_LAYER` is `core` or `app`. `CONCORD_E2E_TIER` names tiers and
/// `CONCORD_E2E_MOMENTS` moments instead. `CONCORD_E2E_SHARD` is this machine's
/// part, as `1/2`, and `CONCORD_E2E_VM` is `before-restart` or `after-restart`.
Future<void> main(List<String> args) async {
  if (args.contains('--check-loopback')) return _checkLoopback();
  final env = Platform.environment;
  if (!isThrowaway(env)) {
    stderr.writeln('This exam takes over the network: CI or a VM only.');
    exit(_refused);
  }
  final log = File(env['CONCORD_E2E_LOG']!).openWrite(mode: FileMode.append);
  void say(String line) {
    final stamped = '[${(Clock.now / 1000).toStringAsFixed(1)}] $line';
    log.writeln(stamped);
    stdout.writeln(stamped);
  }

  Machine.log = say;
  final layer = Layer.values.byName(env['CONCORD_E2E_LAYER'] ?? 'core');
  final entries = _drawn(env, layer);
  say('${layer.name}: ${entries.map((entry) => entry.id).join(', ')}');
  if (entries.isEmpty) {
    await log.flush();
    exit(_passed);
  }

  final seconds = entries.fold(0, (sum, entry) => sum + entry.seconds);
  Timer(Duration(seconds: 180 + 3 * seconds), () async {
    say('FAIL the exam did not end');
    await log.flush();
    exit(_unfinished);
  });
  var code = _failed;
  try {
    code = layer == Layer.app
        ? await _sit(entries, appMoments, AppDrive.open, say, env)
        : await _sitCore(entries, say, env);
  } on Object catch (error, stack) {
    say('FAIL the exam itself broke: $error\n$stack');
  }
  say(code == _passed ? 'ALL PASSED' : 'FAILED');
  await log.close();
  exit(code);
}

List<Entry> _drawn(Map<String, String> env, Layer layer) {
  Set<String> names(String key) => {
    for (final name in (env[key] ?? '').split(','))
      if (name.trim().isNotEmpty) name.trim(),
  };
  if (env['CONCORD_E2E_VM'] == 'after-restart') {
    // Nothing may touch the block ahead of it, the planted leak included.
    return layer == Layer.core
        ? [entryOf(restart), entryOf(plantedLeak)]
        : const [];
  }
  final shard = (env['CONCORD_E2E_SHARD'] ?? '1/1').split('/');
  final tiers = names('CONCORD_E2E_TIER').map(Tier.values.byName).toSet();
  final drawn = draw(
    system: Platform.operatingSystem,
    tiers: tiers.isEmpty ? const {Tier.push} : tiers,
    only: names('CONCORD_E2E_MOMENTS'),
    shard: int.parse(shard.first),
    shards: int.parse(shard.last),
  );
  return drawn.where((entry) => entry.layer == layer).toList();
}

Future<int> _sitCore(
  List<Entry> entries,
  void Function(String) say,
  Map<String, String> env,
) async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  final home = await Directory.systemTemp.createTemp('concord-e2e-');
  AppPath.configureConcord(Directory(await home.resolveSymbolicLinks()));
  if (!await helperReturns()) throw StateError('the Helper is not ready');
  return _sit(
    entries,
    coreMoments,
    CoreDrive.open,
    say,
    env,
    last: env['CONCORD_E2E_VM'] == 'before-restart' ? leaveStrict : null,
  );
}

Future<int> _sit<D extends Drive>(
  List<Entry> entries,
  Map<String, Moment<D>> moments,
  Future<D> Function(Node a, Node b) open,
  void Function(String) say,
  Map<String, String> env, {
  Future<void> Function(D drive)? last,
}) async {
  final adapter = await Machine.adapter();
  say('adapter ${adapter.name}');
  await Machine.addIpv6(adapter);
  final a = await Node.open('A');
  final b = await Node.open('B');
  final exam = Exam<D>(
    drive: await open(a, b),
    adapter: adapter,
    a: a,
    b: b,
    say: say,
  );
  await exam.open();
  for (final entry in entries) {
    await exam.sit(entry, moments[entry.id]!);
  }
  final rows = await exam.close();
  await Machine.removeIpv6(adapter);
  if (last == null) {
    await exam.drive.close();
  } else {
    await last(exam.drive);
  }
  final card = File(env['CONCORD_E2E_ROWS']!).openWrite(mode: FileMode.append);
  for (final row in rows) {
    card.writeln(jsonEncode(row.toJson()));
    final answers = row.answers.map((answer) => answer.text).join(' / ');
    final sign = row.passed ? 'PASS' : (row.turnsRed ? 'FAIL' : 'OWED');
    say('$sign ${row.entry.id}: $answers ${row.problems}');
  }
  await card.close();
  if (exam.blind) return _blind;
  final all = rows.length == entries.length;
  return all && !rows.any((row) => row.turnsRed) ? _passed : _failed;
}

/// As `lib/main_concord.dart` does, so that one build serves both.
Future<void> _checkLoopback() async {
  final core = File(
    Platform.resolvedExecutable,
  ).parent.uri.resolve(Platform.isWindows ? 'concord.exe' : 'concord');
  try {
    final port = await ConcordCheck(ConcordDesktop(core.toFilePath())).run();
    stdout.writeln(
      'Concord 127.0.0.1:$port: HTTP forwarded, stopped, retry blocked',
    );
  } on Object catch (error) {
    stderr.writeln('Concord check failed: $error');
    exit(_failed);
  }
  exit(_passed);
}

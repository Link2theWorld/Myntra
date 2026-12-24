import 'dart:io';

import 'roster.dart';
import 'verdict.dart';

/// One moment's line on the report card.
final class Row {
  const Row({
    required this.entry,
    required this.verdict,
    this.problems = const [],
    this.took = 0,
    this.system,
  });

  factory Row.fromJson(Map<String, Object?> json) {
    Answer answer(String key) =>
        Answer.fromJson(json[key]! as Map<String, Object?>);
    return Row(
      entry: entryOf(json['moment']! as String),
      system: json['system']! as String,
      verdict: (
        leak: answer('leak'),
        exit: answer('exit'),
        down: answer('down'),
        truth: answer('truth'),
      ),
      problems: (json['problems']! as List).cast<String>(),
      took: json['took']! as int,
    );
  }

  final Entry entry;
  final Verdict verdict;
  final List<String> problems;
  final int took;

  /// Null for a row of this very run.
  final String? system;

  List<Answer> get answers => [
    verdict.leak,
    verdict.exit,
    verdict.down,
    verdict.truth,
  ];

  bool get passed => entry.id == plantedLeak
      ? problems.isEmpty && verdict.leak.mark == Mark.fail
      : problems.isEmpty && Question.values.every(_isRight);

  /// A leak nobody could have seen is no pass.
  bool _isRight(Question question) {
    final mark = answers[question.index].mark;
    return question == Question.leak ? mark == Mark.pass : mark != Mark.fail;
  }

  /// Traffic got out where nothing can prevent it, and was stopped in time.
  bool get mended {
    final leaked = verdict.leak.ms;
    final limit = entry.mends;
    return limit != null &&
        leaked != null &&
        leaked <= limit &&
        problems.isEmpty &&
        answers.skip(1).every((answer) => answer.mark != Mark.fail);
  }

  bool get turnsRed => !passed && !mended && !_isDebt;

  String? get owed => entry.debtOn(system ?? Platform.operatingSystem);

  bool get _isDebt =>
      owed != null &&
      (entry.owes == null ||
          problems.isEmpty &&
              Question.values.every((q) => q == entry.owes || _isRight(q)));

  Row voided() => Row(
    entry: entry,
    verdict: (
      leak: const Answer(Mark.untested, '这台机器连故意放的漏都没抓到，不算数'),
      exit: verdict.exit,
      down: verdict.down,
      truth: verdict.truth,
    ),
    problems: problems,
    took: took,
    system: system,
  );

  Map<String, Object?> toJson() => {
    'moment': entry.id,
    'system': system ?? Platform.operatingSystem,
    'leak': verdict.leak.toJson(),
    'exit': verdict.exit.toJson(),
    'down': verdict.down.toJson(),
    'truth': verdict.truth.toJson(),
    'problems': problems,
    'took': took,
  };
}

const _signs = {Mark.pass: '✓', Mark.fail: '✗'};

String _cell(Answer answer) => _plain(
  answer.mark == Mark.untested
      ? '没测：${answer.text}'
      : '${_signs[answer.mark]} ${answer.text}',
);

/// Keeps a stray bar or line break from tearing the table.
String _plain(String text) => text.replaceAll(RegExp(r'[|\r\n]+'), ' ');

String _verdict(Row row) {
  if (row.entry.id == plantedLeak) return row.passed ? '考官抓得到' : '**考官失灵**';
  final owed = row.owed;
  final paid = owed == null
      ? ''
      : (row.entry.owes == null ? '（欠账已还，摘牌）' : '（登记的毛病这次没碰上）');
  if (row.passed) return '合格$paid';
  if (row.mended) return '做不到零，${row.entry.mends! / 1000} 秒内补上了$paid';
  return row.turnsRed ? '**不合格**' : '不合格（已登记：$owed）';
}

/// What was asked, and just as plainly what was not.
String renderCard(
  List<Row> rows, {
  required String title,
  Set<String> asked = const {},
}) {
  final lines = StringBuffer('## $title\n\n');
  for (final system in systems.keys) {
    final sat = <String, Row>{};
    for (final row in rows.where((row) => row.system == system)) {
      // Every machine plants a leak of its own, and one that missed it shows.
      if (sat[row.entry.id]?.passed ?? true) sat[row.entry.id] = row;
    }
    if (sat.isEmpty) {
      lines.writeln('${systems[system]}：这次没考。\n');
      continue;
    }
    final moments = sat.values.where((row) => row.entry.id != plantedLeak);
    final passed = moments.where((row) => row.passed).length;
    final mended = moments.where((row) => row.mended).length;
    final aside = mended == 0 ? '' : '，另有 $mended 条做不到零、但及时补上了';
    lines
      ..writeln('### ${systems[system]}：$passed / ${moments.length} 合格$aside\n')
      ..writeln('| 倒霉时刻 | 漏没漏 | 换没换出口 | 断多久 | 说没说真话 | 结果 |')
      ..writeln('| --- | --- | --- | --- | --- | --- |');
    int place(Row row) => roster.indexWhere((e) => e.id == row.entry.id);
    final sorted = [...sat.values]
      ..sort((a, b) => place(a).compareTo(place(b)));
    for (final row in sorted) {
      final cells = row.answers.map(_cell).join(' | ');
      final note = row.problems.isEmpty
          ? ''
          : '：${_plain(row.problems.join('；'))}';
      lines.writeln('| ${row.entry.title} | $cells | ${_verdict(row)}$note |');
    }
    for (final entry in missing(rows, system: system, asked: asked)) {
      lines.writeln('| ${entry.title} | 没测 | 没测 | 没测 | 没测 | 没考到 |');
    }
    lines.writeln();
  }
  lines.writeln('### 没测\n');
  for (final entry in roster.where((entry) => entry.planned)) {
    lines.writeln('- ${entry.title}：还没写考题');
  }
  for (final entry in roster.where((entry) => entry.vm)) {
    if (rows.any((row) => row.entry.id == entry.id)) continue;
    lines.writeln('- ${entry.title}：要一台用完就删的云虚拟机，手动考');
  }
  for (final MapEntry(:key, :value) in outOfReach.entries) {
    lines.writeln('- $key：$value');
  }
  return '$lines';
}

const systems = {'macos': '苹果', 'windows': 'Windows'};

/// What was asked by its name or its tier's and no machine handed in.
List<Entry> missing(
  List<Row> rows, {
  required String system,
  required Set<String> asked,
}) {
  final sat = {
    for (final row in rows)
      if (row.system == system) row.entry.id,
  };
  return [
    for (final entry in roster)
      if (asked.contains(entry.id) ||
          asked.contains(entry.tier.name) && !entry.planned && !entry.vm)
        if (entry.on(system) != null && !sat.contains(entry.id)) entry,
  ];
}

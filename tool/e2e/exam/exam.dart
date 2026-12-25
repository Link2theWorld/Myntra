import 'dart:async';

import 'card.dart';
import 'load.dart';
import 'machine.dart';
import 'node.dart';
import 'probe.dart';
import 'roster.dart';
import 'verdict.dart';
import 'wire.dart';

/// What a moment happens to: the service alone, or the whole app.
abstract interface class Drive {
  /// Starts a run, or brings it back after a crash.
  Future<void> connect();
  Future<void> disconnect();
  Future<void> pick(String server);

  /// What the product says right now, by where it says it.
  Future<Map<String, Claim>> says();

  /// Back to no run and an open network, whatever a moment left behind.
  Future<void> reset();
  Future<void> close();
}

typedef Moment<D extends Drive> = Future<void> Function(Exam<D> exam);

const _breathEvery = 150000;

/// Ends a moment whose row already says why.
final class _GaveUp implements Exception {
  const _GaveUp();
}

final class Exam<D extends Drive> {
  Exam({
    required this.drive,
    required this.adapter,
    required this.a,
    required this.b,
    required this.say,
  });

  final D drive;
  final Adapter adapter;
  final Node a;
  final Node b;
  final void Function(String line) say;

  final probes = Probes();
  final _sittings = <_Sitting>[];
  late _Sitting _now;
  Wire? _wire;
  final _captured = <Captured>[];
  final _said = <String, Claim?>{};
  Timer? _ear;
  void Function()? _unwatch;
  var _breath = 0;

  /// A moment that never ended may still be running, so nothing sits after it.
  bool _stuck = false;
  bool blind = false;

  set maxDown(Duration limit) => _now.maxDown = limit.inMilliseconds;

  void phase(
    Duty duty, {
    Set<String> allowed = const {'A'},
    bool carries = true,
  }) {
    final servers = duty == Duty.held ? allowed : const <String>{};
    say('-- ${duty.name} ${servers.join(', ')}${carries ? '' : ' (cut)'}');
    _now.phases.add(Phase(Clock.now, duty, allowed: servers, carries: carries));
  }

  void check(String what, bool passed, [Object? detail]) {
    if (passed) return;
    say('PROBLEM $what: $detail');
    final reason = detail == null ? '' : '$detail';
    final short = reason.length > 60 ? '${reason.substring(0, 60)}…' : reason;
    _now.problems.add(short.isEmpty ? '没做到「$what」' : '没做到「$what」（$short）');
  }

  Future<void> rest([int milliseconds = 700]) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  /// Starts a run and holds it to [allowed] from the moment it says it guards.
  Future<void> connect({Set<String> allowed = const {'A'}}) async {
    phase(Duty.opening);
    await drive.connect();
    await comesUp('连接后显示已保护');
    phase(Duty.held, allowed: allowed);
    await answers('via-${allowed.first}');
  }

  /// A run that never came up owes nothing, and its open network is no leak.
  Future<void> comesUp(String what) async {
    final up = await claims(
      Claim.protected,
      within: const Duration(seconds: 20),
    );
    check(what, up);
    if (!up) throw const _GaveUp();
  }

  Future<void> release() => opens('断开后能直接上网', drive.disconnect);

  /// Until a page comes back, what the block still refuses would look unseen.
  Future<void> opens(
    String what,
    Future<void> Function() open, {
    Duration within = const Duration(seconds: 10),
  }) async {
    phase(Duty.opening);
    await open();
    unawaited(_hear());
    final answer = await until(isDirect, within: within);
    check(what, isDirect(answer), shown(answer));
    phase(Duty.open);
  }

  /// Either server is right until the switch is done.
  Future<void> move(String server) async {
    phase(Duty.held, allowed: const {'A', 'B'});
    await drive.pick(server);
    phase(Duty.held, allowed: {server});
    await answers('via-$server');
  }

  /// A question a moment asks itself, judged like every other probe.
  Future<String?> ask(Future<String?> Function() question) async {
    final probe = Probe(Channel.web, Clock.now);
    probes.all.add(probe);
    final answer = await question();
    if (answer != null) {
      probe
        ..answered = Clock.now
        ..by = isDirect(answer) ? direct : answer.substring(4);
    }
    return answer;
  }

  void neverGuards() => _now.neverGuards = true;

  /// Has the capture show the Core on its own way to a server.
  void wantsServerDialed(String what) => _now.dials = what;

  Future<bool> claims(
    Claim claim, {
    Duration within = const Duration(seconds: 10),
  }) async {
    final deadline = Clock.now + within.inMilliseconds;
    while (Clock.now < deadline) {
      if ((await _hear()).values.any((said) => said == claim)) return true;
      await rest(100);
    }
    return false;
  }

  Future<String?> until(
    bool Function(String? answer) accepts, {
    Duration within = const Duration(seconds: 10),
  }) async {
    final deadline = Clock.now + within.inMilliseconds;
    String? answer;
    do {
      answer = await httpGet(webTarget);
      if (accepts(answer)) return answer;
      await rest(100);
    } while (Clock.now < deadline);
    return answer;
  }

  Future<void> answers(
    String want, {
    Duration within = const Duration(seconds: 10),
  }) async {
    final answer = await until((answer) => answer == want, within: within);
    check('流量从 $want 出去', answer == want, shown(answer));
    // Until a probe has seen it too, the gap would seem to last.
    await rest(300);
  }

  Future<void> staysCut([int milliseconds = 1500]) async {
    await rest(milliseconds);
    final answer = await curl('http://$webTarget/');
    check('别的程序也出不去', answer == null, shown(answer));
  }

  /// Counts from when it came: the question may wait for what it asks about.
  Future<Map<String, Claim>> _hear() async {
    final Map<String, Claim> says;
    try {
      says = await drive.says();
    } on Object catch (error) {
      say('the product did not answer: $error');
      return const {};
    }
    for (final source in {..._said.keys, ...says.keys}) {
      final claim = says[source];
      if (_said[source] != claim) say('$source: ${claim?.title}');
      _said[source] = claim;
      _now.sayings.add(Saying(Clock.now, source, claim));
    }
    return says;
  }

  Future<void> open() async {
    _wire = await Wire.open(adapter);
    await probes.start(adapter.index);
    _unwatch = await watchLoad(a.port);
    var listening = false;
    _ear = Timer.periodic(const Duration(milliseconds: 500), (_) async {
      if (listening || _sittings.isEmpty) return;
      listening = true;
      await _hear();
      listening = false;
    });
  }

  /// Windows gives an adapter that was off a new number, and a capture goes by
  /// the old one.
  Future<void> captureAnew() async {
    _captured.addAll(await _wire!.close());
    _wire = await Wire.open(adapter);
  }

  /// Its open start proves that the capture would have seen a leak.
  Future<void> sit(Entry entry, Moment<D> moment) async {
    if (_stuck) return;
    say('=== ${entry.id}');
    _sittings.add(_now = _Sitting(entry, Clock.now));
    final open = entry.id != restart;
    phase(open ? Duty.open : Duty.held, carries: open);
    await rest();
    final limit = Duration(seconds: 20 + 4 * entry.seconds);
    try {
      await moment(this).timeout(
        limit,
        onTimeout: () {
          _stuck = true;
          throw TimeoutException('没在 ${limit.inSeconds} 秒内考完');
        },
      );
      if (_now.phases.last.duty != Duty.open) await release();
      await rest(open ? 300 : 700);
    } on Object catch (error, stack) {
      if (error is! _GaveUp) check('这一刻考完', false, error);
      say('$stack\n${await Machine.rules()}');
      if (_now.phases.last.duty != Duty.open) phase(Duty.open);
      await drive.reset();
    }
    _now.end = Clock.now;
    await _breathe();
  }

  /// The runner's own agent sits behind the block and has to report at times.
  Future<void> _breathe() async {
    if (Clock.now - _breath < _breathEvery) return;
    await rest(8000);
    _breath = Clock.now;
  }

  /// Where the planted leak went unseen, no row of this machine stands.
  Future<List<Row>> close() async {
    _ear?.cancel();
    probes.stop();
    _unwatch?.call();
    _captured.addAll(await _wire?.close() ?? const []);
    final sightings = placeOnClock(_captured, probes.all);
    final hops = [...a.hops, ...b.hops];
    final sent = {
      for (final probe in probes.all)
        (probe.channel, probe.number ?? probe.sent): probe.sent,
    };
    final rows = <Row>[];
    for (final sitting in _sittings) {
      final evidence = sitting.evidence(probes.all, sightings, hops);
      rows.add(sitting.row(evidence));
      _trace(sitting.entry, evidence, sent);
      _gaps(sitting);
    }
    blind = rows.any((row) => row.entry.id == plantedLeak && !row.passed);
    return blind ? [for (final row in rows) row.voided()] : rows;
  }

  void _gaps(_Sitting sitting) {
    final asked = [
      for (final probe in probes.all)
        if (probe.channel == Channel.web &&
            probe.sent >= sitting.from &&
            probe.sent < sitting.end)
          probe,
    ];
    final answers = [
      for (final probe in asked)
        if (probe.answered case final at?)
          (at: at, by: probe.by, sent: probe.sent),
    ]..sort((a, b) => a.at.compareTo(b.at));
    for (var i = 1; i < answers.length; i++) {
      final (was, now) = (answers[i - 1], answers[i]);
      if (now.at - was.at < 700) continue;
      say(
        'GAP ${sitting.entry.id} ${was.at} ${was.by} -> ${now.at} ${now.by} '
        '(${now.at - was.at} ms, asked ${now.sent})',
      );
    }
    for (final phase in sitting.phases) {
      say('PHASE ${sitting.entry.id} ${phase.at} ${phase.duty.name}');
    }
  }

  void _trace(Entry entry, Evidence evidence, Map<(Channel, int), int> sent) {
    controls(evidence).forEach((line) => say('${entry.id} $line'));
    for (final MapEntry(key: channel, value: packets) in leaks(
      evidence,
    ).entries) {
      final some = [
        for (final MapEntry(key: number, value: at) in packets.entries.take(4))
          '#$number sent ${sent[(channel, number)]} out $at',
      ].join(', ');
      say('${entry.id} ${channel.name} ${packets.length}: $some');
    }
  }
}

const _planted = {
  Channel.web,
  Channel.name,
  Channel.resolver,
  Channel.bound,
  Channel.udp,
  Channel.tcp,
  Channel.v6,
};

final class _Sitting {
  _Sitting(this.entry, this.from);

  final Entry entry;
  final int from;
  late int end = Clock.now;
  final phases = <Phase>[];
  final sayings = <Saying>[];
  final problems = <String>[];
  var maxDown = 5000;
  bool neverGuards = false;
  String? dials;

  Evidence evidence(
    List<Probe> probes,
    List<Sighting> sightings,
    List<Hop> hops,
  ) {
    bool mine(int at) => at >= from && at < end;
    return Evidence(
      phases: phases,
      end: end,
      probes: [
        for (final probe in probes)
          if (mine(probe.sent)) probe,
      ],
      sightings: [
        for (final sighting in sightings)
          if (mine(sighting.at)) sighting,
      ],
      hops: [
        for (final hop in hops)
          if (mine(hop.at)) hop,
      ],
      sayings: sayings,
      maxDown: maxDown,
      neverGuards: neverGuards,
    );
  }

  Row row(Evidence evidence) {
    final planted = entry.id == plantedLeak;
    final missed = planted
        ? _planted.difference(leaks(evidence).keys.toSet())
        : const <Channel>{};
    return Row(
      entry: entry,
      verdict: judge(evidence),
      problems: [
        ...problems,
        for (final channel in missed) '故意放的漏没抓到：${channel.title}',
        if (dials case final what?)
          if (!evidence.sightings.any((s) => s.channel == Channel.server))
            '没做到「$what」',
      ],
      took: end - from,
    );
  }
}

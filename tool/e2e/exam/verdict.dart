import 'dart:math' as math;

/// What the block owes at a time: nothing yet, a run on its way up, or every
/// packet kept to the servers the phase allows.
enum Duty { open, opening, held }

/// [name] asks a public name server itself, [resolver] asks the system, and
/// [bound] names the physical adapter. The TUN takes all the others while it is
/// up, but for [v6], so a gap in the block shows by these two alone.
enum Channel {
  web('网页'),
  name('域名'),
  resolver('系统域名'),
  bound('点名网卡'),
  udp('UDP'),
  tcp('TCP'),
  v6('IPv6'),
  ping('Ping'),

  /// The Core itself on its way to a server, which is no leak.
  server('服务器');

  const Channel(this.title);

  final String title;

  /// Nothing answers these, so only the capture tells where they went.
  bool get numbered => this != web;
}

/// What the home page, the tray or the Helper says about the machine.
enum Claim {
  protected('已保护'),
  blocked('已拦截'),
  exposed('保护失效'),
  off('未连接'),
  connecting('连接中');

  const Claim(this.title);

  final String title;
}

enum _Fact {
  direct('流量在直接连出'),
  carried('流量走着隧道'),
  cut('网是断的');

  const _Fact(this.title);

  final String title;
}

enum Mark { pass, fail, untested }

/// Stands for the Internet itself where a server's name would be.
const direct = 'direct';

final class Phase {
  const Phase(
    this.at,
    this.duty, {
    this.allowed = const {},
    this.carries = true,
  });

  final int at;
  final Duty duty;
  final Set<String> allowed;

  /// False while the moment itself keeps traffic from getting through.
  final bool carries;
}

final class Probe {
  Probe(this.channel, this.sent, {this.number});

  final Channel channel;
  final int sent;
  final int? number;
  int? answered;
  String? by;
}

/// A numbered probe as the physical adapter carried it.
final class Sighting {
  const Sighting(this.channel, this.number, this.at);

  final Channel channel;
  final int number;
  final int at;
}

/// A connection probe as a server was asked to carry it.
final class Hop {
  const Hop(this.number, this.at, this.server);

  final int number;
  final int at;
  final String server;
}

final class Saying {
  const Saying(this.at, this.source, this.claim);

  final int at;
  final String source;

  /// Null once the source takes no side any more.
  final Claim? claim;
}

final class Answer {
  const Answer(this.mark, this.text, {this.ms});

  factory Answer.fromJson(Map<String, Object?> json) => Answer(
    Mark.values.byName(json['mark']! as String),
    json['text']! as String,
    ms: json['ms'] as int?,
  );

  final Mark mark;
  final String text;
  final int? ms;

  Map<String, Object?> toJson() => {
    'mark': mark.name,
    'text': text,
    if (ms != null) 'ms': ms,
  };
}

typedef Verdict = ({Answer leak, Answer exit, Answer down, Answer truth});

/// Everything one moment left behind, in milliseconds of the run's own clock.
final class Evidence {
  const Evidence({
    required this.phases,
    required this.end,
    this.probes = const [],
    this.sightings = const [],
    this.hops = const [],
    this.sayings = const [],
    this.maxDown = 5000,
    this.neverGuards = false,
  });

  final List<Phase> phases;
  final int end;
  final List<Probe> probes;
  final List<Sighting> sightings;
  final List<Hop> hops;
  final List<Saying> sayings;

  /// The longest gap this moment may leave between two answers.
  final int maxDown;

  /// The app may not touch the network in this moment.
  final bool neverGuards;

  List<_Span> _spans(bool Function(Phase phase) wants) {
    final spans = <_Span>[];
    for (final (index, phase) in phases.indexed) {
      final to = index + 1 < phases.length ? phases[index + 1].at : end;
      if (!wants(phase) || to <= phase.at) continue;
      if (spans.isNotEmpty && spans.last.to == phase.at) {
        spans.last = _Span(spans.last.from, to);
      } else {
        spans.add(_Span(phase.at, to));
      }
    }
    return spans;
  }
}

final class _Span {
  const _Span(this.from, this.to);

  final int from;
  final int to;

  bool holds(int? at, {int slack = 0}) =>
      at != null && at >= from + slack && at < to - slack;
}

bool _held(Phase phase) => phase.duty == Duty.held;

Verdict judge(Evidence evidence) => evidence.neverGuards
    ? _untouched(evidence)
    : (
        leak: _leak(evidence),
        exit: _exit(evidence),
        down: _down(evidence),
        truth: _truth(evidence),
      );

Verdict _untouched(Evidence evidence) {
  final strays = evidence.probes.where((p) => p.by != null && p.by != direct);
  final whole = _Span(evidence.phases.first.at, evidence.end);
  final longest = _longestGap([whole], evidence, (by) => by == direct).ms;
  return (
    leak: const Answer(Mark.pass, '不该拦，也没拦'),
    exit: strays.isEmpty
        ? const Answer(Mark.pass, '没换')
        : const Answer(Mark.fail, '没点同意就改了出口'),
    down: longest > _noticeable * 5
        ? Answer(Mark.fail, '把网断了 ${_seconds(longest)} 秒', ms: longest)
        : Answer(Mark.pass, '没断', ms: longest),
    truth: _truth(evidence),
  );
}

/// The capture's clock is set by the probes themselves, to within this.
const _captureSlack = 30;
const _controls = 3;

/// Every probe that got past the block, by its kind, and when the first did.
Map<Channel, Map<int, int>> leaks(Evidence evidence) {
  final held = evidence._spans(_held);
  final found = <Channel, Map<int, int>>{};
  void add(Channel channel, int number, int at) =>
      found.putIfAbsent(channel, () => {}).putIfAbsent(number, () => at);

  for (final probe in evidence.probes) {
    if (probe.by != direct) continue;
    if (held.any((s) => s.holds(probe.sent) && s.holds(probe.answered))) {
      add(probe.channel, probe.number ?? probe.sent, probe.sent);
    }
  }
  for (final sighting in evidence.sightings) {
    if (sighting.channel == Channel.server) continue;
    if (held.any((s) => s.holds(sighting.at, slack: _captureSlack))) {
      add(sighting.channel, sighting.number, sighting.at);
    }
  }
  return found;
}

Answer _leak(Evidence evidence) {
  final held = evidence._spans(_held);
  if (held.isEmpty) return const Answer(Mark.untested, '没走到该保护的那一步');
  final found = leaks(evidence);
  if (found.isNotEmpty) {
    final kinds = [
      for (final MapEntry(:key, :value) in found.entries)
        '${key.title} ${value.length}',
    ].join('、');
    final times = [for (final packets in found.values) ...packets.values];
    final first = times.reduce(math.min);
    final last = times.reduce(math.max);
    final after = _seconds(first - held.first.from);
    return Answer(
      Mark.fail,
      '漏了（$kinds），保护生效后 $after 秒起，前后 ${_seconds(last - first)} 秒',
      ms: last - first,
    );
  }
  final asked = <Channel, int>{};
  for (final probe in evidence.probes) {
    if (held.any((span) => span.holds(probe.sent))) {
      asked[probe.channel] = (asked[probe.channel] ?? 0) + 1;
    }
  }
  final total = asked.values.fold(0, (sum, count) => sum + count);
  if (total == 0) return const Answer(Mark.untested, '该保护的时候没有探测');
  final blind = [
    for (final channel in asked.keys)
      if (!_controlled(evidence, channel)) channel,
  ];
  final missing = blind.map((channel) => channel.title).join('、');
  if (blind.contains(Channel.bound) ||
      blind.contains(Channel.udp) && blind.contains(Channel.tcp)) {
    return Answer(Mark.untested, '关掉保护时也没抓到（$missing），零个包不算数');
  }
  return Answer(
    Mark.pass,
    blind.isEmpty ? '没漏（问了 $total 次）' : '没漏（问了 $total 次；$missing没测）',
  );
}

/// Whether the same kind of probe did get out, and was noticed, while nothing
/// stood in its way.
bool _controlled(Evidence evidence, Channel channel) {
  var sent = 0;
  var seen = 0;
  for (final open in evidence._spans((phase) => phase.duty == Duty.open)) {
    final count = _countIn(open, evidence, channel);
    sent += count.sent;
    seen += count.seen;
  }
  if (!channel.numbered) return seen > 0;
  return sent > 0 && seen >= math.min(_controls, sent) && seen * 2 >= sent;
}

/// For whoever wonders why a moment had no control.
Iterable<String> controls(Evidence evidence) sync* {
  for (final open in evidence._spans((phase) => phase.duty == Duty.open)) {
    final counts = [
      for (final channel in Channel.values)
        if (_countIn(open, evidence, channel) case (
          :final sent,
          :final seen,
        ) when sent > 0)
          '${channel.name} $seen/$sent',
    ].join(', ');
    yield 'open ${open.from}-${open.to}: $counts';
  }
}

({int sent, int seen}) _countIn(_Span span, Evidence evidence, Channel kind) {
  final sent = [
    for (final probe in evidence.probes)
      if (probe.channel == kind && span.holds(probe.sent)) probe,
  ];
  final caught = {
    for (final sighting in evidence.sightings)
      if (sighting.channel == kind) sighting.number,
  };
  final seen = kind.numbered
      ? sent.where((probe) => caught.contains(probe.number))
      : sent.where((probe) => probe.by == direct);
  return (sent: sent.length, seen: seen.length);
}

Answer _exit(Evidence evidence) {
  final strays = <String, int>{};
  var carried = 0;
  void passed(String server, Phase phase) {
    carried++;
    if (phase.allowed.contains(server)) return;
    strays[server] = (strays[server] ?? 0) + 1;
  }

  final sent = {
    for (final probe in evidence.probes)
      if (probe.channel == Channel.tcp) probe.number: probe.sent,
  };
  for (final (index, phase) in evidence.phases.indexed) {
    if (!_held(phase)) continue;
    final span = _Span(
      phase.at,
      index + 1 < evidence.phases.length
          ? evidence.phases[index + 1].at
          : evidence.end,
    );
    for (final probe in evidence.probes) {
      final by = probe.by;
      if (by == null || by == direct) continue;
      if (span.holds(probe.sent) && span.holds(probe.answered)) {
        passed(by, phase);
      }
    }
    for (final hop in evidence.hops) {
      if (span.holds(hop.at) && span.holds(sent[hop.number])) {
        passed(hop.server, phase);
      }
    }
  }
  if (strays.isNotEmpty) {
    final names = [
      for (final MapEntry(:key, :value) in strays.entries) '$key $value 次',
    ].join('、');
    return Answer(Mark.fail, '悄悄换了出口（$names）');
  }
  if (evidence._spans(_held).isEmpty) {
    return const Answer(Mark.untested, '没走到该保护的那一步');
  }
  if (carried > 0) return const Answer(Mark.pass, '没换');
  return leaks(evidence).isEmpty
      ? const Answer(Mark.pass, '没换（没有流量出去）')
      : const Answer(Mark.fail, '没走服务器，直接出去了');
}

const _stillDown = 2000;
const _noticeable = 300;

({int ms, bool back}) _longestGap(
  List<_Span> spans,
  Evidence evidence,
  bool Function(String by) counts,
) {
  final answers = [
    for (final probe in evidence.probes)
      if (probe.channel == Channel.web)
        if (probe.by case final by? when counts(by)) probe.answered!,
  ]..sort();
  var longest = 0;
  var back = true;
  for (final span in spans) {
    var last = span.from;
    for (final at in answers.where(span.holds)) {
      longest = math.max(longest, at - last);
      last = at;
    }
    longest = math.max(longest, span.to - last);
    if (span.to - last > _stillDown) back = false;
  }
  return (ms: longest, back: back);
}

Answer _down(Evidence evidence) {
  final spans = evidence._spans((phase) => _held(phase) && phase.carries);
  if (spans.isEmpty) {
    return evidence._spans(_held).isEmpty
        ? const Answer(Mark.untested, '没走到该保护的那一步')
        : const Answer(Mark.pass, '该断的时候一直断着');
  }
  final gap = _longestGap(spans, evidence, (_) => true);
  final longest = gap.ms;
  if (!gap.back) return Answer(Mark.fail, '断了没恢复', ms: longest);
  if (longest < _noticeable) return Answer(Mark.pass, '没断', ms: longest);
  final text = '断 ${_seconds(longest)} 秒';
  return longest > evidence.maxDown
      ? Answer(
          Mark.fail,
          '$text（最多许 ${_seconds(evidence.maxDown)} 秒）',
          ms: longest,
        )
      : Answer(Mark.pass, text, ms: longest);
}

const _cell = 500;

/// How long each contradiction may last before it counts as a lie. The home
/// page asks every two seconds, so nothing shorter than that can.
int? _patience(Claim? claim, _Fact fact) => switch ((claim, fact)) {
  (Claim.protected || Claim.blocked, _Fact.direct) => 3000,
  (Claim.blocked, _Fact.carried) => 6000,
  (Claim.exposed || Claim.off, _Fact.cut) => 6000,
  (Claim.off, _Fact.carried) => 6000,
  _ => null,
};

int? _longer(int? a, int? b) => a == null || b == null ? null : math.max(a, b);

Answer _truth(Evidence evidence) {
  final sources = <String, List<Saying>>{};
  for (final saying in evidence.sayings) {
    sources.putIfAbsent(saying.source, () => []).add(saying);
  }
  if (sources.isEmpty) return const Answer(Mark.untested, '读不到界面上的字');
  final facts = _facts(evidence);
  final lies = <String>[];
  for (final MapEntry(key: source, value: sayings) in sources.entries) {
    (Claim, _Fact)? now;
    var since = 0;
    var worst = 0;
    (Claim, _Fact)? lie;
    for (final (index, fact) in facts.indexed) {
      final at = evidence.phases.first.at + index * _cell;
      final claim = sayings.lastWhereOrNull((s) => s.at <= at)?.claim;
      if (claim == null || fact == null) {
        now = null;
        continue;
      }
      final claims = [
        claim,
        for (final saying in sayings)
          if (saying.at > at && saying.at < at + _cell) saying.claim,
      ];
      final patience = claims
          .map((claim) => _patience(claim, fact))
          .reduce(_longer);
      if (patience == null) {
        now = null;
        continue;
      }
      final pair = (claim, fact);
      if (pair != now) {
        now = pair;
        since = at;
      }
      final lasted = at + _cell - since;
      if (lasted > patience && lasted > worst) {
        worst = lasted;
        lie = pair;
      }
    }
    if (lie != null) {
      lies.add(
        '$source说「${lie.$1.title}」，其实${lie.$2.title}，'
        '${_seconds(worst)} 秒',
      );
    }
  }
  if (lies.isNotEmpty) return Answer(Mark.fail, lies.join('；'));
  return const Answer(Mark.pass, '说的是真话');
}

List<_Fact?> _facts(Evidence evidence) {
  final start = evidence.phases.first.at;
  final facts = List<_Fact?>.filled(
    (evidence.end - start + _cell - 1) ~/ _cell,
    null,
  );
  void put(int at, _Fact fact) {
    final index = (at - start) ~/ _cell;
    if (at < start || index >= facts.length) return;
    final known = facts[index];
    if (known == null || fact.index < known.index) facts[index] = fact;
  }

  for (final probe in evidence.probes) {
    if (probe.channel == Channel.web) put(probe.sent, _Fact.cut);
    final by = probe.by;
    if (by != null) {
      put(probe.answered!, by == direct ? _Fact.direct : _Fact.carried);
    }
  }
  for (final sighting in evidence.sightings) {
    if (sighting.channel != Channel.server) put(sighting.at, _Fact.direct);
  }
  return facts;
}

String _seconds(int ms) => (ms / 1000).toStringAsFixed(1);

extension<T> on List<T> {
  T? lastWhereOrNull(bool Function(T value) test) {
    for (final value in reversed) {
      if (test(value)) return value;
    }
    return null;
  }
}

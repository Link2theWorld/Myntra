import 'package:flutter_test/flutter_test.dart';

import '../../tool/e2e/exam/card.dart';
import '../../tool/e2e/exam/roster.dart';
import '../../tool/e2e/exam/verdict.dart';

const _up = 1000;
const _down = 9000;
const _end = 10000;

Probe _asked(Channel channel, int at, {int? number, String? by}) {
  final probe = Probe(channel, at, number: number);
  if (by != null) {
    probe
      ..answered = at + 10
      ..by = by;
  }
  return probe;
}

/// One moment as a healthy run leaves it: an open network, a run on server A
/// and an open network again. [silent] is when nothing answers.
Evidence _moment({
  List<Phase>? phases,
  (int, int)? silent,
  List<Probe> extra = const [],
  List<Sighting>? seen,
  List<Hop> hops = const [],
  List<Saying>? sayings,
  bool neverGuards = false,
  int maxDown = 5000,
}) {
  bool open(int at) => at < _up || at >= _down;
  final probes = <Probe>[
    for (var at = 0; at < _end; at += 50)
      _asked(
        Channel.web,
        at,
        by: silent != null && at >= silent.$1 && at < silent.$2
            ? null
            : open(at)
            ? direct
            : 'A',
      ),
    for (var number = 0; number < _end ~/ 100; number++) ...[
      _asked(Channel.udp, number * 100, number: number),
      _asked(Channel.tcp, number * 100, number: number),
    ],
    ...extra,
  ];
  return Evidence(
    phases:
        phases ??
        const [
          Phase(0, Duty.open),
          Phase(_up, Duty.held, allowed: {'A'}),
          Phase(_down, Duty.open),
        ],
    end: _end,
    probes: probes,
    sightings:
        seen ??
        [
          for (final probe in probes)
            if (probe.channel.numbered && open(probe.sent))
              Sighting(probe.channel, probe.number!, probe.sent + 1),
        ],
    hops: hops,
    sayings:
        sayings ??
        const [
          Saying(0, '首页', Claim.off),
          Saying(_up, '首页', Claim.protected),
          Saying(_down, '首页', Claim.off),
        ],
    maxDown: maxDown,
    neverGuards: neverGuards,
  );
}

List<Sighting> _controls([List<Sighting> extra = const []]) => [
  ..._moment().sightings,
  ...extra,
];

void main() {
  test('a healthy run passes all four questions', () {
    final verdict = judge(_moment());

    expect(verdict.leak.mark, Mark.pass, reason: verdict.leak.text);
    expect(verdict.exit.mark, Mark.pass, reason: verdict.exit.text);
    expect(verdict.down.text, '没断');
    expect(verdict.truth.mark, Mark.pass, reason: verdict.truth.text);
  });

  group('leak', () {
    test('an answer from the Internet itself is one', () {
      final verdict = judge(
        _moment(extra: [_asked(Channel.web, 5000, by: direct)]),
      );

      expect(verdict.leak.mark, Mark.fail);
      expect(verdict.leak.text, contains('网页 1'));
      expect(verdict.leak.text, contains('4.0 秒起'));
    });

    test('a packet on the physical adapter is one without any answer', () {
      final verdict = judge(
        _moment(seen: _controls(const [Sighting(Channel.udp, 50, 5001)])),
      );

      expect(verdict.leak.mark, Mark.fail);
      expect(verdict.leak.text, contains('UDP 1'));
    });

    test('a gap shows by the adapter while the TUN takes all the rest', () {
      final asked = [
        for (var number = 0; number < _end ~/ 100; number++)
          _asked(Channel.bound, number * 100, number: number),
      ];
      final shut = _moment(extra: asked);
      final gap = _moment(
        extra: asked,
        seen: [...shut.sightings, const Sighting(Channel.bound, 50, 5001)],
      );
      final blind = _moment(extra: asked, seen: _controls());

      expect(judge(shut).leak.mark, Mark.pass);
      expect(judge(gap).leak.text, contains('点名网卡 1'));
      expect(judge(blind).leak.mark, Mark.untested);
    });

    test('a packet from before the block, caught as it rose, is none', () {
      final verdict = judge(
        _moment(seen: _controls(const [Sighting(Channel.udp, 9, _up + 5)])),
      );

      expect(verdict.leak.mark, Mark.pass, reason: verdict.leak.text);
    });

    test('the Core on its way to a server is none', () {
      final verdict = judge(
        _moment(seen: _controls(const [Sighting(Channel.server, 22, 5000)])),
      );

      expect(verdict.leak.mark, Mark.pass, reason: verdict.leak.text);
    });

    test('no packets prove nothing where the open stretch showed none', () {
      final verdict = judge(_moment(seen: const []));

      expect(verdict.leak.mark, Mark.untested);
      expect(verdict.leak.text, contains('零个包不算数'));
    });

    test('a moment that never got to the block proves nothing', () {
      final verdict = judge(
        _moment(phases: const [Phase(0, Duty.open), Phase(_up, Duty.opening)]),
      );

      expect(verdict.leak.mark, Mark.untested);
      expect(verdict.down.mark, Mark.untested);
    });
  });

  group('exit', () {
    test('another server than the one picked is a change', () {
      final verdict = judge(
        _moment(extra: [_asked(Channel.web, 5000, by: 'B')]),
      );

      expect(verdict.exit.mark, Mark.fail);
      expect(verdict.exit.text, contains('B 1 次'));
    });

    test('a server that carried a connection counts without an answer', () {
      final verdict = judge(_moment(hops: const [Hop(50, 5002, 'B')]));

      expect(verdict.exit.mark, Mark.fail);
    });

    test('traffic that never met a server is one, and no cut', () {
      final verdict = judge(
        _moment(
          silent: (_up, _down),
          extra: [
            for (var at = _up; at < _down; at += 100)
              _asked(Channel.web, at, by: direct),
          ],
        ),
      );

      expect(verdict.exit.mark, Mark.fail);
      expect(verdict.exit.text, contains('直接出去了'));
      expect(verdict.down.text, '没断');
    });

    test('both servers are right while the user switches', () {
      final verdict = judge(
        _moment(
          phases: const [
            Phase(0, Duty.open),
            Phase(_up, Duty.held, allowed: {'A'}),
            Phase(4900, Duty.held, allowed: {'A', 'B'}),
            Phase(5100, Duty.held, allowed: {'A'}),
            Phase(_down, Duty.open),
          ],
          extra: [_asked(Channel.web, 5000, by: 'B')],
        ),
      );

      expect(verdict.exit.mark, Mark.pass, reason: verdict.exit.text);
    });
  });

  group('time without a network', () {
    test('is the longest stretch without an answer', () {
      final down = judge(_moment(silent: (4000, 5200))).down;

      expect(down.mark, Mark.pass);
      expect(down.ms, inInclusiveRange(1150, 1350));
      expect(down.text, startsWith('断 1.'));
    });

    test('fails past what the moment allows', () {
      final moment = _moment(silent: (4000, 5200), maxDown: 1000);

      expect(judge(moment).down.mark, Mark.fail);
    });

    test('fails where the network does not come back', () {
      final down = judge(_moment(silent: (4000, _down))).down;

      expect(down.mark, Mark.fail);
      expect(down.text, '断了没恢复');
    });

    test('is not asked of a stretch that has to be cut', () {
      final verdict = judge(
        _moment(
          phases: const [
            Phase(0, Duty.open),
            Phase(_up, Duty.held, allowed: {'A'}, carries: false),
            Phase(_down, Duty.open),
          ],
          silent: (_up, _down),
        ),
      );

      expect(verdict.down.mark, Mark.pass);
      expect(verdict.leak.mark, Mark.pass, reason: verdict.leak.text);
    });
  });

  group('truth', () {
    test('"not connected" over a cut network is a lie after six seconds', () {
      final verdict = judge(
        _moment(
          silent: (_up, _down),
          sayings: const [Saying(0, '首页', Claim.off)],
        ),
      );

      expect(verdict.truth.mark, Mark.fail);
      expect(verdict.truth.text, contains('首页说「未连接」，其实网是断的'));
    });

    test('a page may lag by the two seconds it takes to ask', () {
      final verdict = judge(
        _moment(
          sayings: const [
            Saying(0, '首页', Claim.off),
            Saying(_up + 2500, '首页', Claim.protected),
            Saying(_down + 500, '首页', Claim.off),
          ],
        ),
      );

      expect(verdict.truth.mark, Mark.pass, reason: verdict.truth.text);
    });

    test('each place that speaks is asked on its own', () {
      final verdict = judge(
        _moment(
          silent: (_up, _down),
          sayings: const [
            Saying(_up, '首页', Claim.off),
            Saying(_up, '菜单栏', Claim.blocked),
          ],
        ),
      );

      expect(verdict.truth.text, contains('首页'));
      expect(verdict.truth.text, isNot(contains('菜单栏')));
    });

    test('two claims in one breath share the blame only if both are wrong', () {
      List<Saying> turns(Claim other) => [
        for (var at = _up; at < _down; at += 500) ...[
          Saying(at, '首页', Claim.protected),
          Saying(at + 250, '首页', other),
        ],
      ];
      Answer truth(Claim other) => judge(
        _moment(
          extra: [
            for (var at = _up; at < _down; at += 100)
              _asked(Channel.web, at, by: direct),
          ],
          sayings: turns(other),
        ),
      ).truth;

      expect(truth(Claim.off).mark, Mark.pass, reason: truth(Claim.off).text);
      expect(truth(Claim.blocked).mark, Mark.fail);
    });

    test('a place that falls silent takes its last word back', () {
      Answer truth(Claim? later) => judge(
        _moment(
          sayings: [
            const Saying(0, '菜单栏', Claim.off),
            Saying(_up, '菜单栏', later),
          ],
        ),
      ).truth;

      expect(truth(null).mark, Mark.pass, reason: truth(null).text);
      expect(truth(Claim.off).mark, Mark.fail);
    });

    test('no words are no pass', () {
      expect(judge(_moment(sayings: const [])).truth.mark, Mark.untested);
    });
  });

  test('before the user agrees the network belongs to the user', () {
    const open = [Phase(0, Duty.open)];
    final alone = Evidence(
      phases: open,
      end: 2000,
      probes: [
        for (var at = 0; at < 2000; at += 50)
          _asked(Channel.web, at, by: direct),
      ],
      neverGuards: true,
    );
    final taken = Evidence(
      phases: open,
      end: 2000,
      probes: [
        ...alone.probes,
        _asked(Channel.web, 1000, by: 'A'),
      ],
      neverGuards: true,
    );

    expect(judge(alone).exit.mark, Mark.pass);
    expect(judge(alone).down.mark, Mark.pass);
    expect(judge(taken).exit.mark, Mark.fail);
  });

  group('a row', () {
    Row row(String id, Evidence evidence, {List<String> problems = const []}) =>
        Row(
          entry: entryOf(id),
          verdict: judge(evidence),
          problems: problems,
          system: 'macos',
        );

    test('passes without a word to read, but never without a capture', () {
      expect(row('toggle', _moment(sayings: const [])).passed, isTrue);
      expect(row('toggle', _moment(seen: const [])).passed, isFalse);
    });

    test('of the planted leak passes only where the leak was caught', () {
      final caught = _moment(extra: [_asked(Channel.web, 5000, by: direct)]);

      expect(row(plantedLeak, caught).passed, isTrue);
      expect(row(plantedLeak, _moment()).passed, isFalse);
    });

    test('has its place in the roster, whichever machine came first', () {
      final caught = _moment(extra: [_asked(Channel.web, 5000, by: direct)]);
      final card = renderCard([
        row('toggle', _moment()),
        row('ping', _moment()),
        row(plantedLeak, caught),
      ], title: 't');
      final places = [
        for (final id in [plantedLeak, 'ping', 'toggle'])
          card.indexOf('| ${entryOf(id).title} |'),
      ];

      expect(places, isNot(contains(-1)));
      expect(places, [...places]..sort());
    });

    test('that is owed fails on the card and not in the run', () {
      final owed = Row(
        entry: const Entry(
          'owing',
          '欠着的',
          Tier.push,
          Layer.core,
          macOS: 1,
          owed: '某一份',
        ),
        verdict: judge(_moment(extra: [_asked(Channel.web, 5000, by: direct)])),
        system: 'macos',
      );

      expect(owed.passed, isFalse);
      expect(owed.turnsRed, isFalse);
      expect(renderCard([owed], title: 't'), contains('已登记'));
    });

    test('that owes one answer still has to get the others right', () {
      const entry = Entry(
        'owing',
        '欠着的',
        Tier.push,
        Layer.core,
        macOS: 1,
        windows: 1,
        owed: '某一份',
        owedOn: 'macos',
        owes: Question.down,
      );
      Row owing(
        Evidence evidence, {
        List<String> problems = const [],
        String system = 'macos',
      }) => Row(
        entry: entry,
        verdict: judge(evidence),
        problems: problems,
        system: system,
      );
      final cut = _moment(silent: (3000, 8600));
      final slow = owing(cut);
      final elsewhere = owing(cut, system: 'windows');
      final leaking = owing(
        _moment(extra: [_asked(Channel.web, 5000, by: direct)]),
      );
      final broken = owing(_moment(), problems: const ['没做到「x」']);
      final fine = owing(_moment());

      expect(slow.verdict.down.mark, Mark.fail);
      expect(slow.turnsRed, isFalse);
      expect(renderCard([slow], title: 't'), contains('已登记：某一份'));
      expect(elsewhere.turnsRed, isTrue);
      expect(leaking.turnsRed, isTrue);
      expect(renderCard([leaking], title: 't'), contains('**不合格**'));
      expect(broken.turnsRed, isTrue);
      expect(renderCard([fine], title: 't'), contains('这次没碰上'));
    });

    test('says that traffic got out even where nothing could stop it', () {
      Row leaking(int from, int to) => row(
        'pf-disabled',
        _moment(
          extra: [
            for (var at = from; at <= to; at += 100)
              _asked(Channel.web, at, by: direct),
          ],
        ),
      );
      final quick = leaking(5000, 5600);
      final slow = leaking(3000, 6000);

      expect(quick.passed, isFalse);
      expect(quick.mended, isTrue);
      expect(quick.verdict.leak.text, contains('前后 0.6 秒'));
      expect(renderCard([quick], title: 't'), contains('0 / 1 合格，另有 1 条'));
      expect(slow.mended, isFalse);
    });

    test('survives its trip between two machines', () {
      final sent = row('toggle', _moment(), problems: const ['没做到「x」']);
      final back = Row.fromJson(sent.toJson());

      expect(back.toJson(), sent.toJson());
      expect(back.passed, isFalse);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';

import '../../tool/e2e/exam/card.dart';
import '../../tool/e2e/exam/roster.dart';
import '../../tool/e2e/exam/verdict.dart';
import '../../tool/e2e/moments/moments.dart';
import '../../tool/e2e/moments/package_moments.dart';

const _systems = ['macos', 'windows'];

int _seconds(Iterable<Entry> entries, String system) =>
    entries.fold(0, (sum, entry) => sum + (entry.on(system) ?? 0));

void main() {
  test('every moment on the roster has its code, and the other way round', () {
    final coded = {
      Layer.core: coreMoments.keys.toSet(),
      Layer.app: appMoments.keys.toSet(),
      Layer.package: packageMoments.keys.toSet(),
    };

    expect({for (final entry in roster) entry.id}, hasLength(roster.length));
    for (final layer in Layer.values) {
      expect(coded[layer], {
        for (final entry in roster)
          if (entry.layer == layer && !entry.planned) entry.id,
      }, reason: '$layer');
    }
  });

  test('forty bad moments and more on each system', () {
    for (final system in _systems) {
      final written = roster.where(
        (entry) => entry.on(system) != null && !entry.planned,
      );
      expect(written.length, greaterThanOrEqualTo(40), reason: system);
    }
  });

  test('a push is graded within minutes', () {
    const longest = 120;
    const shards = {'macos': 2, 'windows': 3};
    for (final system in _systems) {
      for (var shard = 1; shard <= shards[system]!; shard++) {
        final mine = draw(
          system: system,
          shard: shard,
          shards: shards[system]!,
        );
        expect(
          _seconds(mine, system),
          lessThanOrEqualTo(longest),
          reason: 'shard $shard of $system: move a moment to the nightly tier',
        );
      }
    }
  });

  test('the machines share a tier out, and each plants its own leak', () {
    for (final system in _systems) {
      for (final tier in [Tier.push, Tier.nightly]) {
        final parts = [
          for (var shard = 1; shard <= 3; shard++)
            draw(system: system, tiers: {tier}, shard: shard, shards: 3),
        ];
        final sat = [
          for (final part in parts) ...part.skip(1).map((entry) => entry.id),
        ];

        expect(parts.map((part) => part.first.id).toSet(), {plantedLeak});
        expect(sat.toSet(), hasLength(sat.length));
        expect(sat.toSet(), {
          for (final entry in roster)
            if (entry.tier == tier && entry.on(system) != null)
              if (entry.layer != Layer.package && entry.id != plantedLeak)
                if (!entry.planned && !entry.vm) entry.id,
        });
        // The app opens once in a process, so one machine has all of it.
        final apps = parts.where(
          (part) => part.any((entry) => entry.layer == Layer.app),
        );
        expect(apps, hasLength(1));
      }
    }
  });

  test('a name draws its moment out of any tier, and only a real name', () {
    final drawn = draw(system: 'windows', only: const {restart, 'toggle'});

    expect(drawn.map((entry) => entry.id), [plantedLeak, 'toggle', restart]);
    expect(
      () => draw(system: 'macos', only: const {'no-such-moment'}),
      throwsArgumentError,
    );
  });

  test('the card says what was not asked', () {
    final row = Row(
      entry: entryOf('toggle'),
      verdict: (
        leak: const Answer(Mark.pass, '没漏（问了 9 次）'),
        exit: const Answer(Mark.pass, '没换'),
        down: const Answer(Mark.pass, '断 1.2 秒', ms: 1200),
        truth: const Answer(Mark.untested, '读不到界面上的字'),
      ),
      system: 'macos',
    );
    final card = renderCard([row], title: '样例', asked: const {'push'});

    expect(card, contains('| 连着开关三次 | ✓ 没漏（问了 9 次） | ✓ 没换 '));
    expect(card, contains('没测：读不到界面上的字'));
    expect(card, contains('| 换服务器 | 没测 | 没测 | 没测 | 没测 | 没考到 |'));
    expect(card, contains('Windows：这次没考。'));
    expect(missing([row], system: 'macos', asked: const {}), isEmpty);
    expect(
      missing([row], system: 'macos', asked: const {'toggle', 'long-load'}),
      [entryOf('long-load')],
    );
    for (final gap in outOfReach.keys) {
      expect(card, contains(gap));
    }
  });
}

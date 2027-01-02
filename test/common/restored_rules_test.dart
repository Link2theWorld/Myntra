import 'package:fl_clash/common/restored_rules.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:flutter_test/flutter_test.dart';

SiteRule _rule(
  int id,
  String site,
  SiteRoute to, {
  SiteScope scope = const SiteScope.all(),
  int? from,
  bool confirmed = true,
}) => SiteRule(
  id: id,
  site: site,
  to: to,
  scope: scope,
  from: from,
  confirmed: confirmed,
);

FrozenRule _frozen(int id, String head, {int? from}) =>
    FrozenRule(id: id, head: head, to: SiteRoute.block, from: from);

SiteRules _merged(
  SiteRules current,
  SiteRules? backup, {
  Set<int> older = const {},
}) =>
    restoreSiteRules(current, backup: backup, older: older, isOverride: false);

Map<String, (SiteRoute, SiteScope)> _goneBy(SiteRules rules) => {
  for (final rule in rules.rules)
    if (rule.confirmed) rule.site: (rule.to, rule.scope),
};

void main() {
  final current = SiteRules(
    rules: [
      _rule(1, 'a.com', SiteRoute.direct),
      _rule(2, 'b.com', SiteRoute.block, from: 21),
    ],
    frozen: [_frozen(3, 'PROCESS-NAME,x', from: 22)],
    dropped: const [
      DroppedRule(id: 4, line: 'MATCH,DIRECT', from: 23),
      DroppedRule(id: 5, line: 'broken'),
    ],
    scripts: const [HeldScript(7, released: true)],
    seen: const {0: 'here', 21: 'x', 22: 'y', 23: 'z', 24: 'deleted'},
  );

  test('overriding takes the backup whole, and nothing when it has no '
      'rules of its own', () {
    final backup = SiteRules(rules: [_rule(9, 'c.com', SiteRoute.block)]);
    SiteRules restored(SiteRules? backup) => restoreSiteRules(
      current,
      backup: backup,
      older: const {21},
      isOverride: true,
    );
    expect(restored(backup), backup);
    expect(restored(null), const SiteRules());
  });

  test('a backup of an older version has its rules brought over anew', () {
    final merged = _merged(current, null, older: const {21, 22, 23, 24});
    expect(merged.rules, [_rule(1, 'a.com', SiteRoute.direct)]);
    expect(merged.frozen, isEmpty);
    expect(merged.dropped, const [DroppedRule(id: 5, line: 'broken')]);
    expect(merged.scripts, current.scripts);
    expect(merged.seen, const {0: 'here'});
    expect(_merged(current, null), current);
  });

  group('merging', () {
    test('adds what is missing here and gives every entry its own number', () {
      final merged = _merged(
        current,
        SiteRules(
          rules: [
            _rule(1, 'c.com', SiteRoute.home),
            _rule(2, 'd.com', SiteRoute.block, from: 31),
          ],
          frozen: [_frozen(3, 'PROCESS-NAME,y', from: 32)],
          dropped: const [DroppedRule(id: 4, line: 'other')],
          scripts: const [HeldScript(7), HeldScript(8)],
          seen: const {0: 'there', 31: 'p', 32: 'q'},
        ),
      );
      expect(_goneBy(merged), {
        'a.com': (SiteRoute.direct, const SiteScope.all()),
        'b.com': (SiteRoute.block, const SiteScope.all()),
        'c.com': (SiteRoute.home, const SiteScope.all()),
        'd.com': (SiteRoute.block, const SiteScope.all()),
      });
      expect(merged.frozen.map((rule) => rule.from), [22, 32]);
      expect(merged.dropped.map((rule) => rule.line), [
        'MATCH,DIRECT',
        'broken',
        'other',
      ]);
      expect(merged.scripts, const [
        HeldScript(7, released: true),
        HeldScript(8),
      ]);
      expect(merged.seen, {...current.seen, 31: 'p', 32: 'q'});
      final ids = [
        ...merged.rules.map((rule) => rule.id),
        ...merged.frozen.map((rule) => rule.id),
        ...merged.dropped.map((rule) => rule.id),
      ];
      expect(ids.toSet(), hasLength(ids.length));
    });

    test('with itself changes nothing that counts', () {
      final merged = _merged(current, current);
      expect(_goneBy(merged), _goneBy(current));
      expect(merged.frozen, current.frozen);
      expect(merged.dropped, current.dropped);
      expect(merged.scripts, current.scripts);
      expect(merged.seen, current.seen);
    });

    test('leaves the sites that are spoken for here alone', () {
      final merged = _merged(
        SiteRules(
          rules: [
            _rule(1, 'a.com', SiteRoute.block),
            _rule(
              2,
              'b.com',
              SiteRoute.block,
              scope: const SiteScope.only({1}),
            ),
          ],
        ),
        SiteRules(
          rules: [
            _rule(8, 'a.com', SiteRoute.direct),
            _rule(9, 'b.com', SiteRoute.direct),
          ],
        ),
      );
      expect(merged.rules.map((rule) => (rule.site, rule.to, rule.scope)), [
        ('b.com', SiteRoute.direct, const SiteScope.except({1})),
        ('a.com', SiteRoute.block, const SiteScope.all()),
        ('b.com', SiteRoute.block, const SiteScope.only({1})),
      ]);
    });

    test('keeps what was made here of a rule both have', () {
      final merged = _merged(
        current,
        SiteRules(
          rules: [_rule(1, 'z.com', SiteRoute.home, from: 21)],
          frozen: [_frozen(2, 'PROCESS-NAME,z', from: 22)],
          dropped: const [DroppedRule(id: 3, line: 'z', from: 23)],
          seen: const {21: 'there'},
        ),
      );
      expect(_goneBy(merged), _goneBy(current));
      expect(merged.frozen, current.frozen);
      expect(merged.dropped, current.dropped);
      expect(merged.seen, current.seen);
    });

    test('has an answer given in the backup settle the question here', () {
      SiteRules asking(int id, int from) => SiteRules(
        rules: [
          _rule(id, 'a.com', SiteRoute.direct, from: from, confirmed: false),
        ],
      );
      final answered = SiteRules(rules: [_rule(6, 'a.com', SiteRoute.direct)]);
      expect(_merged(asking(1, 21), answered).rules.single.confirmed, isTrue);
      expect(_merged(answered, asking(1, 21)).rules.single.confirmed, isTrue);
      expect(
        _merged(asking(1, 21), asking(1, 21)).rules.single.confirmed,
        isFalse,
      );
    });
  });

  test('a scope less another holds what the first alone holds', () {
    const scopes = [
      SiteScope.all(),
      SiteScope.only({1}),
      SiteScope.only({1, 2}),
      SiteScope.only({3}),
      SiteScope.except({1}),
      SiteScope.except({1, 2}),
      SiteScope.except({2, 3}),
    ];
    for (final a in scopes) {
      for (final b in scopes) {
        for (var profile = 1; profile <= 5; profile++) {
          expect(
            a.minus(b)?.holds(profile) ?? false,
            a.holds(profile) && !b.holds(profile),
            reason: '$a less $b in $profile',
          );
        }
      }
    }
  });
}

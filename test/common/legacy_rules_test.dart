import 'package:collection/collection.dart';
import 'package:fl_clash/common/legacy_rules.dart';
import 'package:fl_clash/common/retired_settings.dart';
import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/legacy_rules.dart';

const _here = 88;
const _there = 91;

SiteRules _carried(
  List<LegacyRow> rows, {
  List<LegacyProfile>? profiles,
  bool isMobile = false,
  SiteRules kept = const SiteRules(),
}) => carryLegacyRules(
  kept,
  legacyRules(rows, profiles ?? [legacyProfile(_here), legacyProfile(_there)]),
  isMobile: isMobile,
).rules;

/// Every entry in a few words, `?` standing for one that waits for somebody.
List<String> _shown(SiteRules rules) {
  String scope(SiteScope scope) => [
    if (scope.only.isNotEmpty) ' only ${scope.only.join(' ')}',
    if (scope.except.isNotEmpty) ' except ${scope.except.join(' ')}',
  ].join();
  String way(SiteRoute to, SiteTarget? target) => target == null
      ? to.name
      : [target.name, if (target.or != null) 'or ${target.or}'].join(' ');
  return [
    for (final rule in rules.rules)
      [
        if (rule.exact) '=',
        '${rule.site} -> ${way(rule.to, rule.target)}',
        if (!rule.confirmed) '?',
        scope(rule.scope),
      ].join(),
    for (final rule in rules.frozen)
      [
        '[${[rule.head, if (rule.tail.isNotEmpty) rule.tail].join(' ')}]',
        ' -> ${way(rule.to, rule.target)}',
        scope(rule.scope),
      ].join(),
    for (final rule in rules.dropped) 'x ${rule.line}',
  ];
}

List<String> _from(
  String line, {
  bool isMobile = false,
  Map<String, String> exits = const {},
}) => _shown(
  _carried(
    [legacyRow(1, line)],
    profiles: [legacyProfile(_here, exits: exits)],
    isMobile: isMobile,
  ),
);

void main() {
  group('a rule leads', () {
    for (final (target, exits, expected)
        in <(String, Map<String, String>, List<String>)>[
          ('REJECT', {}, ['a.example -> block']),
          ('REJECT-DROP', {}, ['a.example -> block']),
          ('DIRECT', {}, ['a.example -> direct?']),
          for (final target in ['PASS', 'PASS-RULE', 'COMPATIBLE', 'GLOBAL'])
            (target, {}, ['x DOMAIN-SUFFIX,a.example,$target']),
          ('Games', {}, ['a.example -> Games']),
          ('Games', {'Games': ''}, ['a.example -> Games']),
          ('Games', {'Games': 'Games'}, ['a.example -> Games']),
          ('Games', {'Other': 'Tokyo'}, ['a.example -> Games']),
          (
            'Games',
            {'Games': 'Tokyo'},
            [
              'a.example -> Games except 88',
              'a.example -> Tokyo or Games only 88',
            ],
          ),
          (
            'Games',
            {'Games': 'DIRECT'},
            ['a.example -> Games except 88', 'a.example -> direct? only 88'],
          ),
          for (final refusal in ['REJECT', 'REJECT-DROP'])
            (
              'Games',
              {'Games': refusal},
              ['a.example -> Games except 88', 'a.example -> block only 88'],
            ),
          for (final target in ['PASS', 'PASS-RULE', 'COMPATIBLE', 'GLOBAL'])
            ('Games', {'Games': target}, ['a.example -> Games except 88']),
        ]) {
      test('to $target with $exits', () {
        expect(
          _from('DOMAIN-SUFFIX,a.example,$target', exits: exits),
          expected,
        );
      });
    }

    test('elsewhere in each profile', () {
      final rules = _carried(
        [legacyRow(1, 'DOMAIN,a.example,Games')],
        profiles: [
          legacyProfile(1, exits: {'Games': 'Tokyo'}),
          legacyProfile(2, exits: {'Games': 'Tokyo'}),
          legacyProfile(3, off: {1}),
          legacyProfile(4, exits: {'Games': 'PASS'}),
          legacyProfile(5, exits: {'Games': 'REJECT'}),
          legacyProfile(6),
        ],
      );
      expect(_shown(rules), [
        '=a.example -> Games except 1 2 3 4 5',
        '=a.example -> Tokyo or Games only 1 2',
        '=a.example -> block only 5',
      ]);
      expect(rules.rules.map((rule) => rule.from), everyElement(1));
      expect(rules.rules.map((rule) => rule.id).toSet(), hasLength(3));
    });

    test('nowhere in the other profiles when one had it alone', () {
      final rows = [
        legacyRow(1, 'DOMAIN-SUFFIX,a.example,REJECT', profileId: _here),
        legacyRow(2, 'DOMAIN-SUFFIX,b.example,Games', profileId: _here),
      ];
      expect(
        _shown(
          _carried(
            rows,
            profiles: [
              legacyProfile(_here, exits: {'Games': 'Tokyo'}),
              legacyProfile(_there, exits: {'Games': 'Seoul'}),
            ],
          ),
        ),
        ['a.example -> block only 88', 'b.example -> Tokyo or Games only 88'],
      );
      expect(
        _shown(
          _carried(
            rows,
            profiles: [
              legacyProfile(_here, off: {1, 2}),
            ],
          ),
        ),
        isEmpty,
      );
    });
  });

  group('what it is for is kept as', () {
    for (final (line, desktop, phone) in <(String, String, String?)>[
      ('DOMAIN,a.example,Tokyo', '=a.example -> Tokyo', null),
      ('DOMAIN-SUFFIX,WWW.A.Example,Tokyo', 'www.a.example -> Tokyo', null),
      ('DOMAIN-SUFFIX,例子.example,Tokyo', 'xn--fsqu00a.example -> Tokyo', null),
      for (final site in ['cn', 'io', 'com.cn', 'router.lan'])
        ('DOMAIN-SUFFIX,$site,REJECT', '[DOMAIN-SUFFIX,$site] -> block', null),
      for (final site in [
        'fpcdn.io',
        'fpjs.io',
        'a.fptls.com',
        'withpersona.com',
      ])
        (
          'DOMAIN-SUFFIX,$site,REJECT',
          '[DOMAIN-SUFFIX,$site] -> block',
          '$site -> block?',
        ),
      (
        'DOMAIN-SUFFIX,claude.ai,Tokyo',
        'claude.ai -> Tokyo',
        'claude.ai -> Tokyo?',
      ),
      (
        'DOMAIN,api.claude.ai,REJECT',
        '=api.claude.ai -> block',
        '=api.claude.ai -> block?',
      ),
      ('DOMAIN-SUFFIX,cloudflare.com,Tokyo', 'cloudflare.com -> Tokyo', null),
      for (final wild in ['*.a.example', '+.a.example'])
        (
          'DOMAIN-WILDCARD,$wild,REJECT',
          '[DOMAIN-WILDCARD,$wild] -> block',
          null,
        ),
      ('IP-CIDR,192.0.2.0/24,REJECT,no-resolve', '192.0.2.0/24 -> block', null),
      ('IP-CIDR,192.0.2.9/24,REJECT,no-resolve', '192.0.2.0/24 -> block', null),
      ('IP-CIDR,192.0.2.7/32,Tokyo,no-resolve', '192.0.2.7 -> Tokyo', null),
      ('IP-CIDR,192.0.2.0/24,REJECT', '[IP-CIDR,192.0.2.0/24] -> block', null),
      (
        'IP-CIDR,192.0.2.0/24,REJECT,src,no-resolve',
        '[IP-CIDR,192.0.2.0/24 src,no-resolve] -> block',
        null,
      ),
      (
        'IP-CIDR,10.1.0.0/16,REJECT,no-resolve',
        '[IP-CIDR,10.1.0.0/16 no-resolve] -> block',
        null,
      ),
      for (final head in [
        'IP-CIDR6,2001:db8::/32',
        'IP-CIDR,2001:db8::/32',
        'DOMAIN-KEYWORD,ads',
        r'DOMAIN-REGEX,^ads{1,3}\.',
        'PROCESS-NAME,foo.exe',
        'DST-PORT,80-90/443',
        'AND,((DOMAIN,a.example),(NETWORK,UDP))',
        'RULE-SET,ads',
        'GEOIP,CN',
        'DSCP,46',
      ]) ...[
        ('$head,REJECT', '[$head] -> block', null),
        ('$head,Tokyo', '[$head] -> Tokyo', null),
        ('$head,DIRECT', 'x $head,DIRECT', null),
      ],
      (
        'IP-CIDR,192.0.2.0/24,DIRECT,no-resolve',
        'x IP-CIDR,192.0.2.0/24,DIRECT,no-resolve',
        null,
      ),
      for (final line in [
        'DOMAIN-SUFFIX,claude.ai,DIRECT',
        'DOMAIN-SUFFIX,cn,DIRECT',
        'DOMAIN-SUFFIX,github.io,DIRECT',
        'SUB-RULE,(NETWORK,UDP),other',
        'MATCH,REJECT',
        'DOMAIN,a.example',
        'DOMAIN,,REJECT',
        'DST-PORT,https,REJECT',
        'IP-CIDR,192.0.2.0,REJECT,no-resolve',
        'NOT,((DOMAIN,a.example),(DOMAIN,b.example)),REJECT',
      ])
        (line, 'x $line', null),
    ]) {
      test(line, () {
        String one(List<String> shown) => shown.single.replaceAll(',,', ',');
        expect(one(_from(line)), desktop.replaceAll(',,', ','));
        expect(
          one(_from(line, isMobile: true)),
          (phone ?? desktop).replaceAll(',,', ','),
        );
      });
    }

    test('broken when what it holds would end it early', () {
      for (final (content, target) in [
        ('foo.exe,DIRECT', 'REJECT'),
        ('a.example,REJECT', 'Tokyo'),
        ('foo\n  - MATCH,DIRECT', 'REJECT'),
        ('a.example', 'To\nkyo'),
      ]) {
        for (final isMobile in [false, true]) {
          final rule = Rule(
            id: 1,
            ruleAction: RuleAction.PROCESS_NAME,
            content: content,
            ruleTarget: target,
            customExit: target != 'REJECT',
          );
          final rules = _carried([
            (id: 1, profileId: null, rule: rule, line: rule.rawValue),
          ], isMobile: isMobile);
          final text = rules.encode();
          expect(SiteRules.read(text)?.rules, rules);
          expect(SiteRules.read(text)?.unread, isEmpty);
          if (content == 'a.example') {
            expect(_shown(rules), ['[PROCESS-NAME,a.example] -> To kyo']);
          } else {
            expect(_shown(rules).single, startsWith('x PROCESS-NAME,'));
          }
        }
      }
    });

    test('a line when nobody can read it', () {
      final rules = _carried([
        (id: 7, profileId: null, rule: null, line: 'NEW-TYPE,x\ny,REJECT'),
        legacyRow(8, 'DOMAIN,a.example,REJECT'),
      ]);
      expect(_shown(rules), ['=a.example -> block', 'x NEW-TYPE,x y,REJECT']);
      expect(rules.dropped.single.from, 7);
    });

    test('a site that waits even where others keep it frozen', () {
      final rules = _carried(
        [
          legacyRow(1, 'PROCESS-NAME,foo.exe,REJECT'),
          legacyRow(2, 'DOMAIN-SUFFIX,a.example,Games'),
        ],
        profiles: [
          legacyProfile(_here, exits: {'Games': 'DIRECT'}),
        ],
      );
      expect(_shown(rules), [
        'a.example -> direct? only 88',
        '[PROCESS-NAME,foo.exe] -> block',
        '[DOMAIN-SUFFIX,a.example] -> Games except 88',
      ]);
    });
  });

  group('the old order is kept where', () {
    for (final (name, lines, frozen) in <(String, List<String>, List<int>)>[
      (
        'a program is stopped before a site is let through',
        ['PROCESS-NAME,foo.exe,REJECT', 'DOMAIN-SUFFIX,google.com,Tokyo'],
        [1, 2],
      ),
      (
        'a word is stopped before a site is let through',
        ['DOMAIN-KEYWORD,ads,REJECT', 'DOMAIN-SUFFIX,google.com,Tokyo'],
        [1, 2],
      ),
      (
        'a wider site comes first',
        ['DOMAIN-SUFFIX,a.example,REJECT', 'DOMAIN,b.a.example,Tokyo'],
        [2],
      ),
      (
        'a site comes twice',
        ['DOMAIN-SUFFIX,a.example,REJECT', 'DOMAIN-SUFFIX,a.example,Tokyo'],
        [2],
      ),
      (
        'an address comes before a site',
        ['IP-CIDR,192.0.2.0/24,REJECT,no-resolve', 'DOMAIN,a.example,Tokyo'],
        [2],
      ),
      (
        'one that is kept comes before another',
        [
          'DOMAIN-SUFFIX,a.example,REJECT',
          'DOMAIN,b.a.example,Tokyo',
          'DOMAIN,b.a.example,Seoul',
          'DOMAIN,c.example,Seoul',
        ],
        [2, 3],
      ),
      (
        'nothing else is asked first',
        [
          'DOMAIN,b.a.example,Tokyo',
          'DOMAIN-SUFFIX,a.example,REJECT',
          'PROCESS-NAME,foo.exe,Tokyo',
        ],
        [3],
      ),
      (
        'both lead to the same',
        ['PROCESS-NAME,foo.exe,Tokyo', 'DOMAIN-SUFFIX,a.example,Tokyo'],
        [1],
      ),
      (
        'one that would go directly counts for nothing',
        ['PROCESS-NAME,foo.exe,DIRECT', 'DOMAIN-SUFFIX,a.example,Tokyo'],
        [],
      ),
    ]) {
      test(name, () {
        final rules = _carried([
          for (final (index, line) in lines.indexed) legacyRow(index + 1, line),
        ]);
        expect(rules.frozen.map((rule) => rule.from), frozen);
        expect(
          rules.frozen.map((rule) => rule.id).isSorted((a, b) => a - b),
          isTrue,
        );
      });
    }

    test('only one profile minds', () {
      final rows = [
        legacyRow(1, 'PROCESS-NAME,foo.exe,REJECT', profileId: _here),
        legacyRow(2, 'DOMAIN-SUFFIX,a.example,Tokyo'),
      ];
      expect(_carried(rows).frozen.map((rule) => rule.from), [1, 2]);
      expect(
        _carried(
          rows,
          profiles: [
            legacyProfile(_here, off: {2}),
          ],
        ).frozen.map((rule) => rule.from),
        [1],
      );
    });

    test('a phone asked for a site before all of them', () {
      final rows = [
        legacyRow(1, 'DOMAIN-SUFFIX,claude.ai,Tokyo'),
        legacyRow(2, 'DOMAIN,api.claude.ai,Seoul'),
      ];
      expect(_carried(rows).frozen.map((rule) => rule.from), [2]);
      expect(_carried(rows, isMobile: true).frozen, isEmpty);
    });
  });

  group('the next time', () {
    final profiles = [
      legacyProfile(_here, exits: {'Games': 'Tokyo'}),
      legacyProfile(_there),
    ];
    final rows = [
      legacyRow(1, 'DOMAIN-SUFFIX,a.example,REJECT'),
      legacyRow(2, 'DOMAIN-SUFFIX,b.example,Games'),
      legacyRow(3, 'PROCESS-NAME,foo.exe,Games'),
      legacyRow(4, 'DOMAIN-SUFFIX,c.example,DIRECT'),
      legacyRow(5, 'DOMAIN-KEYWORD,d,DIRECT'),
    ];
    final first = carryLegacyRules(
      const SiteRules(),
      legacyRules(rows, profiles),
      isMobile: false,
    );

    CarriedRules again(
      SiteRules kept, {
      List<LegacyRow>? withRows,
      List<LegacyProfile>? withProfiles,
      bool isMobile = false,
    }) => carryLegacyRules(
      kept,
      legacyRules(withRows ?? rows, withProfiles ?? profiles),
      isMobile: isMobile,
    );

    test('finds nothing new', () {
      expect(first.news, {
        RetiredFeature.rulesMoved,
        RetiredFeature.rulesConfirm,
        RetiredFeature.rulesDropped,
      });
      expect(carriedCounts(first.rules, isMobile: false), {
        RetiredFeature.rulesMoved: 3,
        RetiredFeature.rulesConfirm: 1,
        RetiredFeature.rulesDropped: 1,
      });
      final second = again(first.rules);
      expect(second.news, isEmpty);
      expect(second.rules, same(first.rules));
      final read = SiteRules.read(first.rules.encode())!.rules;
      expect(again(read).rules, same(read));
    });

    test('leaves what somebody changed or deleted here', () {
      final blocked = first.rules.rules.firstWhere((it) => it.from == 1);
      final waiting = first.rules.rules.firstWhere((it) => it.from == 4);
      final kept = first.rules.put(blocked.chosen(SiteRoute.home)).remove({
        waiting.id,
        first.rules.dropped.single.id,
      });
      expect(again(kept).rules, same(kept));

      final reordered = again(kept, withRows: [...rows.skip(1), rows.first]);
      expect(_shown(reordered.rules)..sort(), _shown(kept)..sort());
      expect(reordered.news, isEmpty);
    });

    test('takes up what an older version changed', () {
      final blocked = first.rules.rules.firstWhere((it) => it.from == 1);
      final kept = first.rules.remove({blocked.id});
      final changed = again(
        kept,
        withRows: [
          legacyRow(1, 'DOMAIN-SUFFIX,a.example,Seoul'),
          ...rows.skip(2),
          legacyRow(6, 'DOMAIN-SUFFIX,new.example,REJECT'),
        ],
      );
      expect(_shown(changed.rules), [
        'a.example -> Seoul',
        'c.example -> direct?',
        '[PROCESS-NAME,foo.exe] -> Games except 88',
        '[PROCESS-NAME,foo.exe] -> Tokyo or Games only 88',
        '[DOMAIN-SUFFIX,new.example] -> block',
        'x DOMAIN-KEYWORD,d,DIRECT',
      ]);
      expect(changed.news, {RetiredFeature.rulesMoved});

      final switched = again(
        first.rules,
        withProfiles: [
          legacyProfile(_here, off: {1}, exits: {'Games': 'Seoul'}),
          legacyProfile(_there),
        ],
      );
      expect(
        _shown(switched.rules),
        containsAll([
          'a.example -> block except 88',
          'b.example -> Seoul or Games only 88',
        ]),
      );
    });

    test('goes by what somebody set for the same site', () {
      final own = const SiteRules().put(
        const SiteRule(id: 1, site: 'a.example', to: SiteRoute.home),
      );
      final carried = again(own).rules;
      expect(_shown(carried).where((line) => line.startsWith('a.example')), [
        'a.example -> home',
      ]);
      expect(again(carried).rules, same(carried));
    });

    test('remembers the server that was found', () {
      const found = SiteTarget(
        'Tokyo 2',
        or: 'Games',
        profile: _here,
        print: 'vless|192.0.2.1|443',
      );
      final learned = first.rules.copyWith(
        rules: [
          for (final rule in first.rules.rules)
            rule.target?.or == 'Games' ? rule.copyWith(target: found) : rule,
        ],
      );
      final reordered = again(learned, withRows: rows.reversed.toList());
      expect(reordered.rules.rules.map((rule) => rule.target), contains(found));
      final moved = again(
        learned,
        withProfiles: [
          legacyProfile(_here, exits: {'Games': 'Seoul'}),
        ],
      );
      expect(
        moved.rules.rules.map((rule) => rule.target),
        allOf(
          contains(const SiteTarget('Seoul', or: 'Games')),
          isNot(contains(found)),
        ),
      );
    });

    test('a profile that is gone takes nothing else along', () {
      final own = first.rules.put(
        const SiteRule(
          id: 50,
          site: 'z.example',
          to: SiteRoute.server,
          target: SiteTarget('Tokyo', profile: _here),
        ),
      );
      final left = again(own, withProfiles: [legacyProfile(_there)]);
      expect(left.news, isEmpty);
      expect(left.rules, own.forgetProfile(_here));
      expect(
        again(left.rules, withProfiles: [legacyProfile(_there)]).rules,
        same(left.rules),
      );
      expect(
        again(own, withRows: const [], withProfiles: const []).rules,
        same(own),
        reason: 'an empty database tells nothing',
      );
    });

    test('a broken entry comes back from the database', () {
      final blocked = first.rules.rules.firstWhere((it) => it.from == 1);
      final reading = SiteRules.read(
        first.rules.encode().replaceFirst('"a.example"', '5'),
      )!;
      expect(reading.lostBlock, isTrue);
      expect(reading.rules.rules, isNot(contains(blocked)));
      final back = again(reading.rules);
      expect(_shown(back.rules)..sort(), _shown(first.rules)..sort());
    });

    test('another kind of device goes by its own ways', () {
      final rows = [
        legacyRow(1, 'DOMAIN-SUFFIX,claude.ai,Tokyo'),
        legacyRow(2, 'DOMAIN-SUFFIX,fpjs.io,REJECT'),
        legacyRow(3, 'DOMAIN-SUFFIX,a.example,REJECT'),
      ];
      final desktop = again(const SiteRules(), withRows: rows).rules;
      final own = desktop.rules.last.chosen(SiteRoute.home);
      final phone = again(desktop.put(own), withRows: rows, isMobile: true);
      expect(_shown(phone.rules), [
        'a.example -> home',
        'claude.ai -> Tokyo?',
        'fpjs.io -> block?',
      ]);
      expect(phone.news, {RetiredFeature.rulesConfirm});
      expect(_shown(again(phone.rules, withRows: rows).rules), [
        'a.example -> home',
        'claude.ai -> Tokyo',
        '[DOMAIN-SUFFIX,fpjs.io] -> block',
      ]);
    });
  });

  test('a profile with a script waits for somebody, once', () {
    final old = legacyRules(
      const [],
      [legacyProfile(1, hasScript: true), legacyProfile(2)],
      {3},
    );
    final held = carryLegacyRules(const SiteRules(), old, isMobile: false);
    expect(held.rules.scripts, [const HeldScript(1)]);
    expect(held.news, isEmpty);
    final released = held.rules.copyWith(
      scripts: const [HeldScript(1, released: true)],
    );
    expect(
      carryLegacyRules(released, old, isMobile: false).rules,
      same(released),
    );
  });

  test('what a computer has no word for is counted with what is gone', () {
    final rules = _carried([legacyRow(1, 'DSCP,46,REJECT')]);
    expect(carriedCounts(rules, isMobile: false), {
      RetiredFeature.rulesDropped: 1,
    });
    expect(carriedCounts(rules, isMobile: true), isEmpty);
    expect(
      planSiteRules(
        rules,
        profileId: _here,
        outbounds: const SiteOutbounds(),
        isMobile: false,
      ).states.values.single.status,
      SiteRuleStatus.unsupported,
    );
  });

  test('rules of a backup that nobody can read are shown once', () {
    final rules = withUnreadRules(
      _carried([legacyRow(1, 'DOMAIN,a.example,REJECT')]),
      ['X,1', 'X\n2', 'X,1'],
    );
    expect(_shown(rules).skip(1), ['x X,1', 'x X 2']);
    expect(withUnreadRules(rules, ['X,1']), rules);
    expect(SiteRules.read(rules.encode())?.rules, rules);
  });
}

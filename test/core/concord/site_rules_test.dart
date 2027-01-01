import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/core/concord/china_geodata.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/site_rules.dart';

const _lan = 'IP-CIDR,10.0.0.0/8,REJECT,no-resolve';

const _servers = [
  {'name': 'Tokyo', 'type': 'hysteria2', 'server': '203.0.113.7', 'port': 443},
  {'name': 'US, LA 01', 'type': 'vless', 'server': '203.0.113.8', 'port': 443},
  {'name': 'Plain', 'type': 'direct'},
];

const _groups = [
  {
    'name': 'Proxy',
    'type': 'select',
    'proxies': ['Tokyo', 'US, LA 01', 'DIRECT'],
  },
  {
    'name': 'Abroad',
    'type': 'select',
    'proxies': ['DIRECT', 'Auto', 'Proxy', 'Tokyo'],
  },
  {
    'name': 'Auto',
    'type': 'url-test',
    'url': 'http://example.test/204',
    'proxies': ['Plain', 'US, LA 01'],
  },
];

const _profile = <String, dynamic>{
  'mode': 'rule',
  'proxies': _servers,
  'proxy-groups': _groups,
  'rules': [
    'DOMAIN-SUFFIX,ads.example,REJECT',
    'DOMAIN,video.example,Abroad',
    'GEOIP,CN,DIRECT',
    'MATCH,Proxy',
  ],
};

SiteRule _to(String site, String name, {int id = 1}) => SiteRule(
  id: id,
  site: site,
  to: SiteRoute.server,
  target: SiteTarget(name),
);

SitePlan _planFor(
  Map<String, dynamic> config,
  List<SiteRule> rules, {
  List<FrozenRule> frozen = const [],
}) => planSiteRules(
  SiteRules(rules: rules, frozen: frozen),
  profileId: 88,
  outbounds: SiteOutbounds.fromJson(
    profileOutboundsOf(config),
    nested: config['proxy-providers'] != null,
    matchTarget: 'Proxy',
  ),
  isMobile: false,
);

Map<String, dynamic> _route(
  Map<String, dynamic> config,
  SitePlan plan, {
  bool guarded = false,
  Map<String, String> picks = const {},
  bool china = false,
}) => routeConcordProfile(
  config,
  guarded: guarded,
  sites: plan,
  picks: picks,
  lanRules: [_lan],
  geodata: (cnDomainPath: china ? 'cn.yaml' : null, cnIpPath: null),
);

List<String> _rulesOf(Map<String, dynamic> config) =>
    (config['rules'] as List).cast();

Map<String, Map<String, dynamic>> _groupsOf(Map<String, dynamic> config) => {
  for (final group in (config['proxy-groups'] as List).cast<Map>())
    group['name'] as String: Map.from(group),
};

/// Where a rule for [site] goes first.
String _targetOf(Map<String, dynamic> config, String site) => _rulesOf(
  config,
).firstWhere((rule) => rule.contains(',$site,')).split(',')[2];

Map<String, dynamic> _siteGroupOf(Map<String, dynamic> config, String site) =>
    _groupsOf(config)[_targetOf(config, site)]!;

void main() {
  group('a run gets the lines of the sample', () {
    final samples =
        (jsonDecode(File('test/fixtures/site_rules.json').readAsStringSync())
                as List)
            .cast<Map<String, dynamic>>();

    for (final sample in samples) {
      final outbounds = sample['outbounds'] as Map<String, dynamic>;
      final match = outbounds['match'] as String;
      final config = <String, dynamic>{
        'mode': 'rule',
        'proxies': [...?outbounds['servers'] as List?],
        'proxy-groups': [
          for (final group in outbounds['groups'] as List)
            {
              'name': group['name'],
              'type': group['type'],
              'proxies': group['members'] ?? const <String>[],
              if (group['runtime'] == true) 'include-all-providers': true,
            },
        ],
        if (outbounds['nested'] == true)
          'proxy-providers': {
            'nested': {'type': 'http', 'url': 'https://example.test/'},
          },
        'rules': ['MATCH,$match'],
      };
      for (final (run, guarded) in [('guarded', true), ('own', false)]) {
        final outcome = sample['outcomes'][run] as Map<String, dynamic>;
        final plan = SitePlan.fromJson(outcome['plan'] as Map<String, dynamic>);

        String nameOf(SiteGroup group) =>
            !guarded && group.of == SiteGroupKind.group && group.name == match
            ? match
            : concordSiteGroup(group.of, group.name);

        // What comes of a nested subscription may leave directly.
        final isOpen = !guarded && outbounds['nested'] == true;

        List<String> named(Object? lines) => [
          for (final line in (lines! as List).cast<String>())
            line
                .replaceAllMapped(
                  RegExp(r'Myntra REFUSAL(?: (\d+))?'),
                  (match) => match[1] == null
                      ? concordRefusalGroup
                      : nameOf(plan.groups[int.parse(match[1]!) - 1]),
                )
                .replaceFirst(
                  RegExp(',$match\$'),
                  isOpen
                      ? ',${concordSiteGroup(SiteGroupKind.group, match)}'
                      : ',$match',
                ),
        ];

        test('${sample['name']}, $run', () {
          final routed = _route(config, plan, guarded: guarded);
          final rules = _rulesOf(routed).map(withoutBrowsers).toList();
          final site = named(outcome['site']);
          final frozen = named(outcome['frozen']);
          final start = rules.indexOf(_lan) + 1;

          expect(rules.sublist(start, start + site.length), site);
          expect(
            rules.where(frozen.contains),
            guarded ? everyElement(isIn(frozen)) : frozen,
          );
          for (final MapEntry(key: name, value: group) in _groupsOf(
            routed,
          ).entries) {
            if (isConcordHiddenGroup(name) && name != concordRefusalGroup) {
              expect(group['empty-fallback'], 'REJECT');
              expect(group['proxies'], isNot(contains('DIRECT')));
            }
          }
        });
      }
    }
  });

  group('the order of', () {
    final plan = _planFor(
      _profile,
      [_to('a.example', 'US, LA 01')],
      frozen: const [
        FrozenRule(id: 2, head: 'DOMAIN-KEYWORD,tracker', to: SiteRoute.block),
      ],
    );
    final name = concordSiteGroup(SiteGroupKind.server, 'US, LA 01');

    test('a guarded run', () {
      final rules = _rulesOf(
        _route(
          {
            ..._profile,
            'hosts': {'dns.example': '192.0.2.1'},
          },
          plan,
          guarded: true,
          china: true,
        ),
      );
      int at(String start) =>
          rules.indexWhere((rule) => rule.startsWith(start));

      final order = [
        at('DOMAIN-SUFFIX,a.example,'),
        rules.indexOf('DOMAIN-SUFFIX,a.example,$concordRefusalGroup'),
        at('DOMAIN-SUFFIX,fpcdn.io,Myntra'),
        at('RULE-SET,$concordCnDomainProvider'),
        at('DOMAIN-KEYWORD,tracker,REJECT'),
        at('DOMAIN-SUFFIX,ads.example,REJECT'),
        at('NETWORK,UDP,Myntra UDP'),
      ];
      expect(at(_lan), lessThan(order.first));
      expect(order.toSet().length, order.length);
      expect(order, orderedEquals([...order]..sort()));
      expect(rules, isNot(contains('GEOIP,CN,DIRECT')));
    });

    test('a run that keeps the rules of the profile', () {
      final rules = _rulesOf(_route(_profile, plan));
      expect(rules.take(3), [
        _lan,
        'DOMAIN-SUFFIX,a.example,$name',
        'DOMAIN-SUFFIX,a.example,REJECT',
      ]);
      expect(rules.skip(rules.length - 5), [
        'DOMAIN-KEYWORD,tracker,REJECT',
        ..._profile['rules'] as List,
      ]);
    });
  });

  test('a plan with nothing in it changes nothing', () {
    for (final guarded in [true, false]) {
      for (final mode in ['rule', 'global']) {
        final config = {..._profile, 'mode': mode};
        expect(
          _route(config, const SitePlan(), guarded: guarded),
          routeConcordProfile(config, guarded: guarded, lanRules: [_lan]),
        );
      }
    }
  });

  test('the same site goes by a group of the same name whatever is added', () {
    final before = _route(
      _profile,
      _planFor(_profile, [_to('b.example', 'Tokyo')]),
    );
    final after = _route(
      _profile,
      _planFor(_profile, [
        _to('b.example', 'Tokyo'),
        _to('a.b.example', 'US, LA 01', id: 2),
      ]),
    );
    expect(_targetOf(before, 'b.example'), _targetOf(after, 'b.example'));
  });

  test('a name with a comma is the server it was picked for', () {
    final plan = _planFor(_profile, [_to('a.example', 'US, LA 01')]);
    for (final guarded in [true, false]) {
      final group = _siteGroupOf(
        _route(_profile, plan, guarded: guarded),
        'a.example',
      );
      expect(group['proxies'], ['US, LA 01']);
    }
  });

  test('a group without a line that goes to it is not written', () {
    const plan = SitePlan(
      site: [
        (
          head: 'DOMAIN-SUFFIX,a.example',
          end: 'g1',
          tail: '',
          exposedOnly: true,
        ),
      ],
      groups: [SiteGroup(id: 'g1', of: SiteGroupKind.server, name: 'Tokyo')],
    );
    final name = concordSiteGroup(SiteGroupKind.server, 'Tokyo');
    expect(_groupsOf(_route(_profile, plan, guarded: true))[name], isNull);
    expect(_groupsOf(_route(_profile, plan))[name], isNotNull);
  });

  group('a site that goes to a group', () {
    final plan = _planFor(_profile, [_to('a.example', 'Abroad')]);
    String copyOf(String name) => concordSiteGroup(SiteGroupKind.group, name);

    test('takes what is picked in it, without what leaves directly', () {
      final routed = _route(
        {..._profile, 'mode': 'global'},
        plan,
        guarded: true,
      );
      expect(_siteGroupOf(routed, 'a.example')['proxies'], ['Abroad']);
      expect(_groupsOf(routed)['Abroad']!['proxies'], [
        'Auto',
        'Proxy',
        'Tokyo',
      ]);
      expect(_groupsOf(routed)['Auto']!['proxies'], ['US, LA 01']);
    });

    test('goes by a copy where the profile keeps its own', () {
      final routed = _route(_profile, plan);
      final groups = _groupsOf(routed);
      for (final group in _groups) {
        expect(groups[group['name']], group);
      }
      expect(_targetOf(routed, 'a.example'), copyOf('Abroad'));
      expect(groups[copyOf('Abroad')], {
        'name': copyOf('Abroad'),
        'type': 'select',
        'hidden': true,
        'proxies': [copyOf('Auto'), 'Proxy', 'Tokyo'],
        'exclude-type': isA<String>(),
        'empty-fallback': 'REJECT',
      });
      expect(groups[copyOf('Auto')]!['proxies'], ['US, LA 01']);
      expect(groups[copyOf('Auto')]!['type'], 'url-test');
      expect(groups, isNot(contains(copyOf('Proxy'))));
    });

    test('follows what is picked in it', () {
      final routed = _route(_profile, plan);
      expect(siteGroupPicks(routed, {'Abroad': 'Tokyo', 'Proxy': 'Tokyo'}), {
        copyOf('Abroad'): 'Tokyo',
      });
      expect(siteGroupPicks(routed, {'Abroad': 'Auto'}), {
        copyOf('Abroad'): copyOf('Auto'),
      });
      for (final pick in ['DIRECT', 'Gone']) {
        expect(siteGroupPicks(routed, {'Abroad': pick}), isEmpty);
      }
      final guarded = _route(_profile, plan, guarded: true);
      expect(siteGroupPicks(guarded, {'Abroad': 'Tokyo'}), isEmpty);
    });

    test('of itself ends somewhere', () {
      final config = {
        ..._profile,
        'proxy-groups': [
          ..._groups,
          {
            'name': 'Loop',
            'type': 'select',
            'proxies': ['Loop', 'Abroad', 'Tokyo'],
          },
        ],
      };
      final routed = _route(
        config,
        _planFor(config, [_to('a.example', 'Loop')]),
      );
      expect(_groupsOf(routed)[copyOf('Loop')]!['proxies'], [
        copyOf('Loop'),
        copyOf('Abroad'),
        'Tokyo',
      ]);
    });
  });

  group('a site that follows Home', () {
    const rule = SiteRule(id: 1, site: 'a.example', to: SiteRoute.home);
    final plan = _planFor(_profile, const [rule]);

    test('goes where Home does', () {
      expect(_targetOf(_route(_profile, plan), 'a.example'), 'Proxy');
      for (final config in [
        {..._profile, 'mode': 'global'},
        {
          ..._profile,
          'rules': ['MATCH,Myntra'],
        },
      ]) {
        expect(_targetOf(_route(config, plan), 'a.example'), 'Myntra');
      }
      expect(
        _targetOf(_route(_profile, plan, guarded: true), 'a.example'),
        'Myntra',
      );
    });

    test('goes by a copy without what leaves directly', () {
      Map<String, dynamic> routeTo(String home, Map<String, String> picks) =>
          _route(
            {
              ..._profile,
              'rules': ['MATCH,$home'],
            },
            plan,
            picks: picks,
          );
      String copyOf(String name) => concordSiteGroup(SiteGroupKind.group, name);

      final first = routeTo('Abroad', const {});
      expect(_targetOf(first, 'a.example'), copyOf('Abroad'));
      expect(_siteGroupOf(first, 'a.example')['proxies'], [
        copyOf('Auto'),
        copyOf('Proxy'),
        'Tokyo',
      ]);
      expect(_groupsOf(first)['Abroad'], _groups[1]);

      final picked = routeTo('Proxy', const {'Proxy': 'DIRECT'});
      expect(_targetOf(picked, 'a.example'), copyOf('Proxy'));
      expect(_siteGroupOf(picked, 'a.example')['proxies'], [
        'Tokyo',
        'US, LA 01',
      ]);

      final other = routeTo('Abroad', const {
        'Abroad': 'Proxy',
        'Proxy': 'Tokyo',
      });
      expect(_targetOf(other, 'a.example'), 'Abroad');
      expect(_groupsOf(other).keys.where(isConcordHiddenGroup), isEmpty);
    });

    test('waits for the servers of a nested subscription', () {
      const nested = {
        'name': 'Nested',
        'type': 'select',
        'use': ['sub'],
        'proxies': ['DIRECT'],
      };
      final config = {
        ..._profile,
        'proxy-groups': const [nested],
        'proxy-providers': const {
          'sub': {'type': 'http', 'url': 'https://example.test/'},
        },
        'rules': const ['MATCH,Nested'],
      };
      const picks = {'Nested': 'Osaka'};
      final name = concordSiteGroup(SiteGroupKind.group, 'Nested');
      final held = _route(config, plan, picks: picks);
      expect(_targetOf(held, 'a.example'), 'Nested');
      final bare = _route({...config}..remove('proxies'), plan, picks: picks);
      expect(_targetOf(bare, 'a.example'), name);
      expect(_siteGroupOf(bare, 'a.example')['proxies'], isEmpty);
      expect(_siteGroupOf(bare, 'a.example')['empty-fallback'], 'REJECT');
      expect(siteGroupPicks(bare, picks), {name: 'Osaka'});
      expect(siteGroupPicks(bare, {'Nested': 'DIRECT'}), isEmpty);
    });

    test('goes by our own group where its has no server', () {
      final routed = _route({
        ..._profile,
        'proxy-groups': const [
          {
            'name': 'Direct',
            'type': 'select',
            'proxies': ['DIRECT', 'Plain'],
          },
        ],
        'rules': ['MATCH,Direct'],
      }, plan);
      expect(_targetOf(routed, 'a.example'), 'Myntra');
      expect(_groupsOf(routed)['Myntra']!['proxies'], ['Tokyo', 'US, LA 01']);
    });

    test('is refused where even our name leaves directly', () {
      final config = {
        ..._profile,
        'proxy-groups': [
          {
            'name': 'Myntra',
            'type': 'select',
            'proxies': ['DIRECT'],
          },
        ],
        'rules': ['MATCH,DIRECT'],
      };
      expect(_targetOf(_route(config, plan), 'a.example'), 'REJECT');
    });
  });

  test('a direct site is direct for browsers on the two ports of a page', () {
    final plan = _planFor(_profile, const [
      SiteRule(
        id: 1,
        site: 'www.bank.example',
        exact: true,
        to: SiteRoute.direct,
      ),
    ]);
    for (final (guarded, refusal) in [
      (true, concordRefusalGroup),
      (false, 'REJECT'),
    ]) {
      final rules = _rulesOf(
        _route(_profile, plan, guarded: guarded),
      ).map(withoutBrowsers).where((rule) => rule.contains('www.bank.example'));
      const site = '(DOMAIN,www.bank.example)';
      const page = '(OR,((DST-PORT,80),(DST-PORT,443)))';
      expect(rules, [
        'AND,($site,(NETWORK,TCP),$page,(browsers)),DIRECT',
        'AND,($site,(NETWORK,UDP),(DST-PORT,443),(browsers)),$refusal',
      ]);
    }
  });

  group('the checks an identity page runs', () {
    const check = 'fpcdn.io';

    test('leave where somebody had claude.ai go', () {
      final plan = _planFor(_profile, [_to('claude.ai', 'US, LA 01')]);
      for (final guarded in [true, false]) {
        final routed = _route(_profile, plan, guarded: guarded);
        final target = _targetOf(routed, 'claude.ai');
        expect(_targetOf(routed, check), target);
        expect(_groupsOf(routed)[target]!['proxies'], ['US, LA 01']);
      }
    });

    test('stay where they were for a rule of any other site', () {
      const direct = SiteRule(
        id: 3,
        site: 'www.bank.example',
        exact: true,
        to: SiteRoute.direct,
      );
      final plan = _planFor(_profile, [
        _to('a.example', 'US, LA 01'),
        _to('b.example', 'Abroad', id: 2),
        direct,
      ]);
      List<String> checksIn(Map<String, dynamic> routed) => [
        for (final rule in _rulesOf(routed))
          if (rule.contains(',$check,')) rule,
      ];
      final quiet = {
        ..._profile,
        'rules': ['MATCH,Proxy'],
      };
      for (final guarded in [true, false]) {
        for (final (config, count) in [(_profile, 1), (quiet, 0)]) {
          final routed = _route(config, plan, guarded: guarded);
          final before = _route(config, const SitePlan(), guarded: guarded);
          expect(checksIn(routed), hasLength(count));
          expect(checksIn(routed), checksIn(before));
        }
      }
    });
  });

  test('a rule of an older version is filtered as it was', () {
    const old = [
      FrozenRule(
        id: 1,
        head: 'DOMAIN-KEYWORD,tube',
        to: SiteRoute.server,
        target: SiteTarget('US, LA 01'),
      ),
      FrozenRule(
        id: 2,
        head: 'DOMAIN-KEYWORD,same',
        to: SiteRoute.server,
        target: SiteTarget('Proxy'),
      ),
    ];
    final plan = _planFor(_profile, const [], frozen: old);
    String lineOf(String word, SiteGroupKind of, String name) =>
        'DOMAIN-KEYWORD,$word,${concordSiteGroup(of, name)}';
    final kept = lineOf('tube', SiteGroupKind.server, 'US, LA 01');

    final guarded = _route(_profile, plan, guarded: true);
    expect(_rulesOf(guarded).where((rule) => rule.contains('DOMAIN-KEYWORD')), [
      kept,
    ]);
    expect(
      _groupsOf(guarded),
      isNot(contains(concordSiteGroup(SiteGroupKind.group, 'Proxy'))),
    );
    expect(
      _rulesOf(
        _route(_profile, plan),
      ).where((rule) => rule.contains('DOMAIN-KEYWORD')),
      [kept, 'DOMAIN-KEYWORD,same,Proxy'],
    );
  });
}

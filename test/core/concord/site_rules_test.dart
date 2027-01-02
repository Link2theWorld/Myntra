import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/core/concord/china_geodata.dart';
import 'package:fl_clash/core/concord/inner_groups.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:fl_clash/core/concord/provider_compat.dart';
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
  bool china = false,
}) => routeConcordProfile(
  config,
  guarded: guarded,
  sites: plan,
  lanRules: [_lan],
  geodata: (cnDomainPath: china ? 'cn.yaml' : null, cnIpPath: null),
);

/// What a run goes by, made in the order the app makes it in.
Map<String, dynamic> _held(
  Map<String, dynamic> config,
  SitePlan plan,
  Map<String, String> picks, {
  bool guarded = false,
}) {
  final routed = _route(config, plan, guarded: guarded);
  return holdMissingPicks(routed, {...picks, ...siteGroupPicks(routed, picks)});
}

const _nested = {'Osaka': 'vless', 'Inner': 'direct'};

(Map<String, dynamic>, Map<String, String>) _anyProfile(Random random) {
  T any<T>(List<T> items) => items[random.nextInt(items.length)];
  bool once(int times) => random.nextInt(times) == 0;
  final servers = {
    if (once(2)) 'S0': 'vless',
    if (once(2)) 'S1': 'hysteria2',
    if (once(2)) 'Plain': 'direct',
  };
  final names = ['G0', 'G1', 'G2', if (once(6)) 'Myntra'];
  final nodes = [...servers.keys, 'DIRECT', 'REJECT'];
  final hasNested = once(2);
  final groups = [
    for (final (index, name) in names.indexed)
      {
        'name': name,
        'type': any(['select', 'select', 'url-test']),
        'proxies': [
          for (final member in [...nodes, ...names.skip(index + 1)])
            if (once(2)) member,
        ]..shuffle(random),
        if (once(5)) 'include-all': true,
        if (hasNested && once(3)) 'use': ['sub'],
        if (once(5)) 'default-selected': any([...nodes, 'G2', 'Gone']),
      },
  ];
  for (final group in groups) {
    final members = group['proxies']! as List;
    if (members.isEmpty) {
      members.add('DIRECT');
    }
  }
  final config = <String, dynamic>{
    'mode': once(4) ? 'global' : 'rule',
    'proxies': [
      for (final MapEntry(key: name, value: type) in servers.entries)
        {'name': name, 'type': type, 'server': '203.0.113.7', 'port': 443},
    ],
    'proxy-groups': groups,
    if (hasNested)
      'proxy-providers': {
        'sub': {'type': 'http', 'url': 'https://example.test/'},
      },
    'rules': [
      'GEOIP,CN,DIRECT',
      'MATCH,${any([...names, 'DIRECT'])}',
    ],
  };
  final choices = [...nodes, ..._nested.keys, 'G1', 'G2', 'Gone'];
  return (
    config,
    {
      for (final name in {...names, 'Myntra'})
        if (once(2)) name: any(choices),
    },
  );
}

/// The types of all that [name] may come to, going by groups as the Core does.
Set<String> _exitsOf(
  Map<String, dynamic> config,
  String name,
  Map<String, String> picks,
) {
  final groups = _groupsOf(config);
  final chosen = {...picks, ...siteGroupPicks(config, picks)};
  final own = {
    for (final proxy in (config['proxies'] as List? ?? const []).cast<Map>())
      '${proxy['name']}': '${proxy['type']}',
  };
  final types = {..._nested, ...own, 'DIRECT': 'direct', 'REJECT': 'reject'};
  final exits = <String>{};
  final pending = [name];
  final seen = <String>{};
  while (pending.isNotEmpty) {
    final next = pending.removeLast();
    final group = groups[next];
    if (group == null) {
      exits.add(types[next] ?? 'missing');
      continue;
    }
    if (!seen.add(next)) {
      continue;
    }
    final isAll = group['include-all'] == true;
    final excluded = '${group['exclude-type']}'.toLowerCase().split('|');
    final members = {
      for (final member in [
        ...?group['proxies'] as List?,
        if (isAll) ...own.keys,
        if (config['proxy-providers'] != null &&
            (isAll ||
                group['use'] != null ||
                group['include-all-providers'] == true))
          ..._nested.keys.where(RegExp('${group['filter'] ?? ''}').hasMatch),
      ])
        if (groups.containsKey(member) || !excluded.contains(types[member]))
          member as String,
    };
    if (members.isEmpty) {
      exits.add(group['empty-fallback'] == 'REJECT' ? 'reject' : 'direct');
    } else if (group['type'] == 'select') {
      pending.add(
        [
          chosen[next] ?? group['default-selected'],
          members.first,
        ].firstWhere(members.contains),
      );
    } else {
      pending.addAll(members);
    }
  }
  return exits;
}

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

        final servers = (outbounds['servers'] as List? ?? const []).cast<Map>();
        final home = (outbounds['groups'] as List).cast<Map>().firstWhere(
          (group) => group['name'] == match,
        );
        final isOpen =
            !guarded &&
            (home['runtime'] == true ||
                servers.any(
                  (server) =>
                      server['type'] == 'direct' &&
                      (home['members'] as List).contains(server['name']),
                ));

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
            if (isConcordInnerGroup(name) && name != concordRefusalGroup) {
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
        'proxies': [copyOf('Auto'), copyOf('Proxy'), 'Tokyo'],
        'exclude-type': isA<String>(),
        'empty-fallback': 'REJECT',
      });
      expect(groups[copyOf('Auto')]!['proxies'], ['US, LA 01']);
      expect(groups[copyOf('Auto')]!['type'], 'url-test');
      expect(groups[copyOf('Proxy')]!['proxies'], ['Tokyo', 'US, LA 01']);
    });

    test('follows what is picked in it', () {
      final routed = _route(_profile, plan);
      expect(siteGroupPicks(routed, {'Abroad': 'Tokyo', 'Other': 'Tokyo'}), {
        copyOf('Abroad'): 'Tokyo',
      });
      for (final (pick, next) in [
        ('Auto', copyOf('Auto')),
        ('DIRECT', copyOf('Auto')),
        ('Gone', 'Gone'),
      ]) {
        expect(siteGroupPicks(routed, {'Abroad': pick}), {
          copyOf('Abroad'): next,
        });
      }
      final guarded = _route(_profile, plan, guarded: true);
      for (final pick in ['Tokyo', 'Gone']) {
        expect(siteGroupPicks(guarded, {'Abroad': pick}), isEmpty);
      }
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

    String copyOf(String name) => concordSiteGroup(SiteGroupKind.group, name);

    Map<String, dynamic> home(Map<String, dynamic> group) => {
      ..._profile,
      'proxy-groups': [group, ..._groups],
      'rules': ['MATCH,${group['name']}'],
    };

    test('goes where Home does', () {
      final servers = home({
        'name': 'Servers',
        'type': 'select',
        'proxies': ['Nearby', 'Tokyo'],
      });
      (servers['proxy-groups'] as List).add({
        'name': 'Nearby',
        'type': 'url-test',
        'proxies': ['Tokyo', 'US, LA 01'],
      });
      expect(_targetOf(_route(servers, plan), 'a.example'), 'Servers');
      expect(
        _groupsOf(
          _route(servers, plan),
        ).keys.where((name) => isConcordInnerGroup(name)),
        isEmpty,
      );
      for (final config in [
        {..._profile, 'mode': 'global'},
        {
          ..._profile,
          'rules': ['MATCH,Myntra'],
        },
        {
          ..._profile,
          'rules': ['MATCH,DIRECT'],
        },
      ]) {
        expect(_targetOf(_route(config, plan), 'a.example'), 'Myntra');
      }
      expect(
        _targetOf(_route(_profile, plan, guarded: true), 'a.example'),
        'Myntra',
      );
    });

    test('goes by a copy where somebody could pick what leaves directly', () {
      final routed = _route({
        ..._profile,
        'rules': ['MATCH,Abroad'],
      }, plan);
      expect(_targetOf(routed, 'a.example'), copyOf('Abroad'));
      expect(_siteGroupOf(routed, 'a.example')['proxies'], [
        copyOf('Auto'),
        copyOf('Proxy'),
        'Tokyo',
      ]);
      expect(_groupsOf(routed)['Abroad'], _groups[1]);
    });

    test('has a copy take the same one until somebody picks', () {
      for (final (chosen, same) in [
        ('US, LA 01', 'US, LA 01'),
        ('Auto', copyOf('Auto')),
      ]) {
        final routed = _route(
          home({
            'name': 'Chosen',
            'type': 'select',
            'proxies': ['Tokyo', 'Auto', 'US, LA 01', 'DIRECT'],
            'default-selected': chosen,
          }),
          plan,
        );
        expect(_siteGroupOf(routed, 'a.example')['default-selected'], same);
      }
    });

    test('goes by our own group where its has no server', () {
      final config = home(const {
        'name': 'Nothing',
        'type': 'select',
        'proxies': ['DIRECT', 'Plain'],
      });
      for (final picks in const [
        <String, String>{},
        {'Myntra': 'Gone', 'Nothing': 'Gone'},
      ]) {
        final held = _held(config, plan, picks);
        expect(_targetOf(held, 'a.example'), copyOf('Myntra'));
        expect(_siteGroupOf(held, 'a.example')['proxies'], [
          'Tokyo',
          'US, LA 01',
        ]);
      }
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
      expect(_siteGroupOf(_route(config, plan), 'a.example')['proxies'], [
        'REJECT',
      ]);
    });
  });

  group('a server picked that is gone', () {
    String copyOf(String name) => concordSiteGroup(SiteGroupKind.group, name);
    final config = {
      ..._profile,
      'proxy-groups': [
        {
          'name': 'Nested',
          'type': 'select',
          'use': ['sub'],
          'proxies': ['DIRECT'],
        },
        ..._groups,
      ],
      'proxy-providers': const {
        'sub': {'type': 'http', 'url': 'https://example.test/'},
      },
      'rules': const ['MATCH,Nested'],
    };
    final plan = _planFor(config, [
      const SiteRule(id: 1, site: 'a.example', to: SiteRoute.home),
      _to('b.example', 'Abroad', id: 2),
    ]);

    test('has a site that follows Home refused as Home is', () {
      for (final servers in [_servers, const <Map<String, Object>>[]]) {
        final held = _held(
          {...config, 'proxies': servers},
          plan,
          const {'Nested': 'Osaka'},
        );
        expect(_targetOf(held, 'a.example'), copyOf('Nested'));
        expect(_siteGroupOf(held, 'a.example')['proxies'], [
          concordBlockedGroup,
        ]);
        expect(_groupsOf(held)[concordBlockedGroup]!['proxies'], ['REJECT']);
      }
    });

    test('has a site of another group follow Home without going direct', () {
      final held = _held(config, plan, const {
        'Nested': 'DIRECT',
        'Abroad': 'Gone',
      });
      expect(_siteGroupOf(held, 'b.example')['proxies'], [
        copyOf('Nested'),
        copyOf('Auto'),
        copyOf('Proxy'),
        'Tokyo',
      ]);
      expect(_siteGroupOf(held, 'a.example')['proxies'], isEmpty);
      expect(_siteGroupOf(held, 'a.example')['empty-fallback'], 'REJECT');
    });
  });

  test('no site leaves directly that was not told to', () {
    for (var seed = 0; seed < 4000; seed++) {
      final random = Random(seed);
      final (config, picks) = _anyProfile(random);
      final targets = ['S0', 'S1', 'Plain', 'G0', 'G1', 'G2', 'Osaka', 'Gone'];
      final plan = _planFor(config, [
        const SiteRule(id: 1, site: 'a.example', to: SiteRoute.home),
        for (final (index, site) in ['b.example', 'c.example'].indexed)
          SiteRule(
            id: index + 2,
            site: site,
            to: SiteRoute.server,
            from: random.nextBool() ? 7 : null,
            target: SiteTarget(
              targets[random.nextInt(targets.length)],
              profile: random.nextBool() ? 88 : null,
            ),
          ),
      ]);
      for (final guarded in [true, false]) {
        final held = _held(config, plan, picks, guarded: guarded);
        for (final rule in _rulesOf(held)) {
          if (rule.startsWith('DOMAIN-SUFFIX,')) {
            expect(
              _exitsOf(held, rule.split(',')[2], picks),
              isNot(contains('direct')),
              reason: 'seed $seed, guarded $guarded, $rule',
            );
          }
        }
      }
    }
  });

  test('sites keep to their rules beside ways in, lists and first lists', () {
    const ways = ['S0', 'Plain', 'G0', 'G1', 'DIRECT', 'Gone'];
    for (var seed = 0; seed < 1000; seed++) {
      final random = Random(seed);
      final (profile, picks) = _anyProfile(random);
      String way() => ways[random.nextInt(ways.length)];
      final config = {
        ...profile,
        'listeners': [
          for (final name in ['one', 'two'])
            {'name': name, 'type': 'mixed', 'port': 1, 'proxy': way()},
        ],
        'rule-providers': {
          for (final name in ['one', 'two'])
            name: {'type': 'http', 'url': 'https://a.test/', 'proxy': way()},
        },
      };
      final plan = _planFor(config, [
        const SiteRule(id: 1, site: 'a.example', to: SiteRoute.home),
        _to('b.example', way(), id: 2),
        _to('c.example', 'Osaka', id: 3),
      ]);
      for (final guarded in [true, false]) {
        final reason = 'seed $seed, guarded $guarded';
        var held = _held(config, plan, picks, guarded: guarded);
        if (!guarded && held['proxy-providers'] != null) {
          held = settleConcordFirstLists(held, const ['sub']);
        }
        final rules = _rulesOf(held);
        final doors = [
          for (final rule in rules)
            if (rule.startsWith('IN-NAME,')) rule,
        ];
        expect(doors, guarded ? isEmpty : hasLength(2), reason: reason);
        expect(rules.take(doors.length), doors, reason: reason);
        for (final rule in rules.where((r) => r.startsWith('DOMAIN-SUFFIX,'))) {
          final target = rule.split(',')[2];
          expect(target, isNot(concordFirstListGroup), reason: reason);
          expect(
            _exitsOf(held, target, picks),
            isNot(contains('direct')),
            reason: '$reason, $rule',
          );
        }
        for (final list in (held['rule-providers'] as Map).values) {
          if ((list as Map)['type'] != 'http') continue;
          final proxy = list['proxy'] as String;
          expect(
            _exitsOf(held, proxy, picks),
            isNot(contains('missing')),
            reason: '$reason, $proxy',
          );
        }
      }
    }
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

  test('the checks of an identity page leave by a server beside a block', () {
    const block = SiteRule(id: 2, site: 'ads.example', to: SiteRoute.block);
    final plans = [
      _planFor(_profile, const [block]),
      _planFor(_profile, [block, _to('claude.ai', 'Tokyo')]),
      _planFor(
        _profile,
        const [block],
        frozen: const [
          FrozenRule(
            id: 3,
            head: 'DOMAIN-SUFFIX,ai',
            to: SiteRoute.server,
            target: SiteTarget('Tokyo'),
          ),
        ],
      ),
    ];
    for (final rules in [
      ['MATCH,DIRECT'],
      ['GEOIP,CN,DIRECT', 'MATCH,Abroad'],
    ]) {
      for (final guarded in [true, false]) {
        final config = {..._profile, 'rules': rules};
        for (final (index, plan) in plans.indexed) {
          final routed = _held(config, plan, const {
            'Myntra': 'US, LA 01',
          }, guarded: guarded);
          final exits = _exitsOf(routed, _targetOf(routed, 'fpcdn.io'), const {
            'Myntra': 'US, LA 01',
          });
          expect(exits, {if (index == 0) 'vless' else 'hysteria2'});
        }
      }
    }
  });

  test('the checks of an identity page stay on a server beside a rule of an '
      'older version for what refuses', () {
    final config = {
      ..._profile,
      'proxy-groups': [
        ..._groups,
        {
          'name': 'Filter',
          'type': 'select',
          'proxies': ['DIRECT', 'REJECT'],
        },
      ],
      'rules': ['MATCH,DIRECT'],
    };
    const old = FrozenRule(
      id: 1,
      head: 'DOMAIN-KEYWORD,tube',
      to: SiteRoute.server,
      target: SiteTarget('Filter'),
    );
    final plan = _planFor(config, const [], frozen: const [old]);
    const picks = {'Myntra': 'Tokyo'};
    final own = _held(config, plan, picks);
    for (final site in ['fpcdn.io', 'tube']) {
      expect(_exitsOf(own, _targetOf(own, site), picks), {'hysteria2'});
    }
    final guarded = _route(config, plan, guarded: true);
    expect(
      _rulesOf(guarded),
      _rulesOf(_route(config, const SitePlan(), guarded: true)),
    );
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
      [kept, lineOf('same', SiteGroupKind.group, 'Proxy')],
    );
  });
}

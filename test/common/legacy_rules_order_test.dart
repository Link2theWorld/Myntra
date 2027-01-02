import 'dart:math';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/legacy_rules.dart';
import 'package:fl_clash/common/site_address.dart';
import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/clash_config.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/legacy_rules.dart';

/// Goes over far more tables with `--dart-define=LEGACY_TABLES=60000`.
const _tables = int.fromEnvironment('LEGACY_TABLES', defaultValue: 1500);

const _sites = [
  'x.com',
  'a.x.com',
  'b.a.x.com',
  'c.x.com',
  'y.org',
  'a.y.org',
  'claude.ai',
  'api.claude.ai',
  'cloudflare.com',
  'challenges.cloudflare.com',
  'fpjs.io',
];
const _programs = ['foo', 'bar'];
const _words = ['a', 'x', 'com'];
const _endings = ['com', 'ai'];
const _ranges = ['192.0.2.0/24', '192.0.2.7/32', '198.51.100.0/24'];
const _exits = ['Tokyo', 'Games', 'Pick', 'Direct', 'Filter', 'Plain'];

typedef _Connection = ({String host, String address, String program});

final List<_Connection> _connections = [
  for (final program in _programs)
    for (final (host, address) in [
      for (final (index, site) in [
        ..._sites,
        'd.b.a.x.com',
        'n.y.org',
        'z.net',
      ].indexed)
        (site, ['192.0.2.7', '192.0.2.9', _chinese][index % 3]),
      ('', '192.0.2.7'),
      ('', '192.0.2.9'),
      ('', '198.51.100.1'),
      ('', '203.0.113.9'),
    ])
      (host: host, address: address, program: program),
];

const _chinese = '203.0.113.5';
const _Connection _claude = (
  host: 'claude.ai',
  address: '203.0.113.5',
  program: 'bar',
);

enum _Run { guarded, global, own, phone }

/// Answers a connection as the Core does, going down the list.
class _Core {
  _Core(Map<String, dynamic> routed, this.picks)
    : _rules = (routed['rules'] as List).cast(),
      _groups = {
        for (final group in (routed['proxy-groups'] as List).cast<Map>())
          '${group['name']}': group,
      },
      _types = {
        for (final proxy in (routed['proxies'] as List).cast<Map>())
          '${proxy['name']}': '${proxy['type']}',
      };

  final List<String> _rules;
  final Map<String, Map> _groups;
  final Map<String, String> _types;
  final Map<String, String> picks;

  String answer(_Connection connection) {
    for (final line in _rules) {
      final rule = Rule.parse(line, id: 0);
      if (rule.ruleAction == RuleAction.MATCH || fits(rule, connection)) {
        return exitOf(rule.ruleTarget!);
      }
    }
    return 'DIRECT';
  }

  String exitOf(String name, [int depth = 0]) {
    final group = _groups[name];
    if (group == null || depth > 9) {
      return switch (_types[name]) {
        'direct' => 'DIRECT',
        'reject' => 'REJECT',
        null when !const {'DIRECT', 'REJECT', 'REJECT-DROP'}.contains(name) =>
          throw StateError('no $name'),
        _ when name == 'REJECT-DROP' => 'REJECT',
        _ => name,
      };
    }
    final members = (group['proxies'] as List).cast<String>();
    return exitOf(
      [
                picks[name],
                group['default-selected'],
              ].firstWhereOrNull(members.contains)
              as String? ??
          members.first,
      depth + 1,
    );
  }

  bool fits(Rule rule, _Connection to) {
    final content = rule.content ?? '';
    bool isMet(Match condition) =>
        fits(Rule.parse('${condition[1]},-', id: 0), to);
    final conditions = RegExp(r'\(([^()]+)\)').allMatches(content);
    return switch (rule.ruleAction) {
      RuleAction.DOMAIN => to.host == content,
      RuleAction.DOMAIN_SUFFIX =>
        to.host.isNotEmpty && isSiteUnder(to.host, content),
      RuleAction.DOMAIN_KEYWORD => to.host.contains(content),
      RuleAction.PROCESS_NAME => to.program == content,
      RuleAction.PROCESS_NAME_REGEX => RegExp(
        content.replaceFirst('(?i)', ''),
        caseSensitive: false,
      ).hasMatch(to.program),
      RuleAction.NETWORK => content == 'TCP',
      RuleAction.DST_PORT => content == '443',
      RuleAction.IP_CIDR =>
        (to.host.isEmpty || !rule.noResolve) && _holds(content, to.address),
      RuleAction.GEOIP => to.address == _chinese,
      RuleAction.IP_CIDR6 || RuleAction.RULE_SET => false,
      RuleAction.AND => conditions.every(isMet),
      RuleAction.OR => conditions.any(isMet),
      final action => throw StateError('no $action in $content'),
    };
  }
}

bool _holds(String range, String address) {
  int valueOf(String text) =>
      text.split('.').fold(0, (value, part) => value << 8 | int.parse(part));
  final [start, bits] = range.split('/');
  final shift = 32 - int.parse(bits);
  return valueOf(start) >> shift == valueOf(address) >> shift;
}

/// What the older version put before the rules of the profile.
List<String> _formerLines(
  List<LegacyRow> rows,
  LegacyProfile profile,
  Set<String> outbounds,
  String fallback,
) => [
  for (final (:id, :profileId, :rule, line: _) in rows)
    if ((profileId == null || profileId == profile.id) &&
        !profile.off.contains(id))
      rule!
          .copyWith(
            ruleTarget: switch (rule) {
              Rule(customExit: false) => rule.ruleTarget,
              _ => [profile.exits[rule.ruleTarget], rule.ruleTarget].firstWhere(
                (name) =>
                    const {'DIRECT', 'REJECT'}.contains(name) ||
                    outbounds.contains(name),
                orElse: () => fallback,
              ),
            },
          )
          .rawValue,
];

Map<String, dynamic> _route(
  Map<String, dynamic> config,
  _Run run, [
  SitePlan plan = const SitePlan(),
]) => routeConcordProfile(
  {...config, 'mode': run == _Run.global ? 'global' : 'rule'},
  guarded: run == _Run.guarded || run == _Run.phone,
  sites: plan,
);

_Core _core(Map<String, dynamic> routed, Map<String, String> picks) {
  final held = {...picks, ...siteGroupPicks(routed, picks)};
  return _Core(holdMissingPicks(routed, held), held);
}

void main() {
  T any<T>(Random random, List<T> items) => items[random.nextInt(items.length)];

  (Map<String, dynamic>, Set<String>, String) anyProfile(Random random) {
    bool once(int times) => random.nextInt(times) == 0;
    final servers = [
      if (!once(4)) 'Tokyo',
      if (!once(4)) 'Seoul',
      if (once(2)) 'Plain',
    ];
    final groups = [
      if (!once(3)) ('Pick', [...servers, 'DIRECT']..shuffle(random)),
      if (once(2)) ('Direct', ['DIRECT', ...servers.take(1)]),
      if (once(2)) ('Filter', ['DIRECT', 'REJECT']),
      if (once(3)) ('Games', [...servers.reversed, 'REJECT']),
    ];
    final names = {...servers, for (final (name, _) in groups) name};
    final match = any(random, [
      for (final (name, _) in groups)
        if (name != 'Filter') name,
      'DIRECT',
    ]);
    return (
      {
        'proxies': [
          for (final name in servers)
            {
              'name': name,
              'type': name == 'Plain' ? 'direct' : 'vless',
              'server': '203.0.113.7',
              'port': 443,
            },
        ],
        'proxy-groups': [
          for (final (name, members) in groups)
            {'name': name, 'type': 'select', 'proxies': members},
        ],
        'rules': [
          if (once(2))
            'DOMAIN-SUFFIX,a.x.com,${any(random, ['REJECT', match])}',
          if (once(3)) 'DOMAIN-KEYWORD,y,DIRECT',
          if (once(2)) 'GEOIP,CN,DIRECT',
          'MATCH,$match',
        ],
      },
      names,
      match,
    );
  }

  LegacyRow anyRow(Random random, int id) {
    final content = switch (random.nextInt(12)) {
      < 5 => 'DOMAIN-SUFFIX,${any(random, _sites)}',
      < 8 => 'DOMAIN,${any(random, _sites)}',
      8 => 'PROCESS-NAME,${any(random, _programs)}',
      9 => any(random, [
        'DOMAIN-KEYWORD,${any(random, _words)}',
        'DOMAIN-SUFFIX,${any(random, _endings)}',
      ]),
      _ => 'IP-CIDR,${any(random, _ranges)}',
    };
    final target = any(random, ['REJECT', 'REJECT', 'DIRECT', ..._exits]);
    final row = legacyRow(
      id,
      '$content,$target${id.isEven ? ',no-resolve' : ''}',
      profileId: any(random, [null, null, 1, 2]),
    );
    return row;
  }

  for (final run in _Run.values) {
    test('whatever the rules were, they lead where they did: ${run.name}', () {
      final random = Random(run.index + 1);
      var carried = 0;
      var compared = 0;
      for (var table = 0; table < _tables; table++) {
        final rows =
            [
              for (var id = 1; id <= 1 + random.nextInt(6); id++)
                anyRow(random, id),
            ]..sort(
              (a, b) => a.profileId == b.profileId
                  ? 0
                  : (a.profileId ?? 9) - (b.profileId ?? 9),
            );
        final profiles = [
          for (final id in [1, 2])
            legacyProfile(
              id,
              off: {
                for (final row in rows)
                  if (random.nextInt(7) == 0) row.id,
              },
              exits: {
                for (final exit in _exits)
                  if (random.nextBool())
                    exit: any(random, [
                      ..._exits,
                      'Seoul',
                      'Gone',
                      'DIRECT',
                      'REJECT',
                    ]),
              },
            ),
        ];
        final rules = carryLegacyRules(
          const SiteRules(),
          legacyRules(rows, profiles),
          isMobile: run == _Run.phone,
        ).rules;
        carried += rules.rules.length;
        for (final profile in profiles) {
          final (config, names, match) = anyProfile(random);
          final servers = names.where(const {'Seoul', 'Tokyo'}.contains);
          final pick = any(random, ['', ...servers]);
          final firstOfPick = (config['proxy-groups'] as List)
              .cast<Map>()
              .firstWhereOrNull((group) => group['name'] == 'Pick')?['proxies']
              .first;
          final picks = {
            if (pick.isNotEmpty) concordLockdownGroup: pick,
            // One that is direct unless picked otherwise counts as direct now.
            if (firstOfPick != 'DIRECT' && firstOfPick != 'Plain')
              'Pick': any(random, [...servers, 'DIRECT']),
            'Filter': any(random, ['', 'REJECT', 'DIRECT']),
          };
          final former = _core(
            _route({
              ...config,
              'rules': [
                ..._formerLines(rows, profile, names, match),
                ...config['rules'] as List,
              ],
            }, run),
            picks,
          );
          final plan = planSiteRules(
            rules,
            profileId: profile.id,
            outbounds: SiteOutbounds.fromJson(
              profileOutboundsOf(config),
              matchTarget: match,
            ),
            isMobile: run == _Run.phone,
            picks: picks,
          );
          final now = _core(_route(config, run, plan), picks);
          final behind = _core(
            _route(
              config,
              run,
              SitePlan(frozen: plan.frozen, groups: plan.groups),
            ),
            picks,
          );
          for (final connection in _connections) {
            final isPhone = run == _Run.phone;
            final before = isPhone && _isSafeguarded(connection.host)
                ? _safe
                : former.answer(connection);
            final after = isPhone
                ? _siteAnswer(now, plan, connection) ??
                      (_isSafeguarded(connection.host)
                          ? _safe
                          : behind.answer(connection))
                : now.answer(connection);
            compared++;
            final isCheck = isConcordIdentityCheck(connection.host);
            if (before == after ||
                before == 'DIRECT' && run == _Run.own ||
                isCheck && run == _Run.own && after != 'DIRECT' ||
                isCheck && after == now.answer(_claude)) {
              continue;
            }
            fail(
              '$connection: $before, now $after\n'
              '${rows.map((row) => '${row.profileId} ${row.line}').join('\n')}\n'
              '$profile\n$config\n$picks\n$rules\n${plan.toJson()}',
            );
          }
        }
      }
      expect(carried, greaterThan(_tables));
      expect(compared, _tables * 2 * _connections.length);
    });
  }

  test('a site that somebody had a rule for no longer counts as Chinese', () {
    final rows = [legacyRow(1, 'DOMAIN-SUFFIX,x.com,REJECT')];
    final profile = legacyProfile(1);
    const config = {
      'proxies': [
        {'name': 'Tokyo', 'type': 'vless', 'server': 'a.example', 'port': 443},
      ],
      'proxy-groups': <Object?>[],
      'rules': ['MATCH,Myntra'],
    };
    List<String> linesWith(List<String> former, SitePlan plan) =>
        (routeConcordProfile(
                  {
                    ...config,
                    'rules': [...former, ...config['rules']!],
                  },
                  guarded: true,
                  sites: plan,
                  geodata: (cnDomainPath: 'cn.mrs', cnIpPath: null),
                )['rules']
                as List)
            .cast();
    bool isBehindChina(List<String> lines) =>
        lines.indexWhere((line) => line.contains(',x.com,')) >
        lines.indexWhere((line) => line.startsWith('RULE-SET,'));
    final rules = carryLegacyRules(
      const SiteRules(),
      legacyRules(rows, [profile]),
      isMobile: false,
    ).rules;
    final plan = planSiteRules(
      rules,
      profileId: 1,
      outbounds: const SiteOutbounds(),
      isMobile: false,
    );
    expect(
      isBehindChina(
        linesWith(
          _formerLines(rows, profile, const {}, 'Myntra'),
          const SitePlan(),
        ),
      ),
      isTrue,
    );
    expect(isBehindChina(linesWith(const [], plan)), isFalse);
  });
}

const _safe = 'kept safe';

bool _isSafeguarded(String host) =>
    concordSafeguardedDomains.any((domain) => isSiteUnder(host, domain));

/// What a phone finds among the lines of the sites, its own sites included.
String? _siteAnswer(_Core core, SitePlan plan, _Connection connection) {
  for (final line in plan.site) {
    final rule = Rule.parse('${line.head},${line.end},${line.tail}', id: 0);
    if (line.end != SiteEnd.udp && core.fits(rule, connection)) {
      return switch (line.end) {
        SiteEnd.guard => _safe,
        SiteEnd.refuse => 'REJECT',
        SiteEnd.home => core.exitOf(concordLockdownGroup),
        final id => core.exitOf(switch (plan.groups.firstWhere(
          (group) => group.id == id,
        )) {
          SiteGroup(:final of, :final name) => concordSiteGroup(of, name),
        }),
      };
    }
  }
  return null;
}

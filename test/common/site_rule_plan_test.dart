import 'dart:convert';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/site_address.dart';
import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/core/concord/outbound_compat.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/site_rules.dart';

const _profile = 88;
const _loaded =
    'AND,((DOMAIN-SUFFIX,a.example),(NETWORK,TCP),'
    '(OR,((DST-PORT,80),(DST-PORT,443)))';
const _asked = 'AND,((DOMAIN-SUFFIX,a.example),(NETWORK,UDP),(DST-PORT,443)';

SiteServer _server(String name, {String type = 'hysteria2', int? port = 443}) =>
    (name: name, type: type, server: '$name.example', port: port);

SiteServerGroup _group(
  String name,
  List<String> members, {
  String type = 'select',
  bool runtime = false,
  bool excludes = false,
}) => (
  name: name,
  type: type,
  members: members,
  runtime: runtime,
  excludes: excludes,
);

final _outbounds = SiteOutbounds(
  servers: [
    _server('首尔'),
    _server('东京'),
    _server('直连', type: 'direct'),
  ],
  groups: [
    _group('选择', ['首尔', '东京']),
  ],
  matchTarget: '选择',
);

var _ids = 0;

SiteRule _rule(
  String site,
  SiteRoute to, {
  int? id,
  SiteTarget? target,
  bool exact = false,
  SiteScope scope = const SiteScope.all(),
  int? from,
  bool confirmed = true,
}) => SiteRule(
  id: id ?? ++_ids,
  site: site,
  to: to,
  target: target,
  exact: exact,
  scope: scope,
  from: from,
  confirmed: confirmed,
);

SiteRule _toServer(String site, SiteTarget target, {int? id, int? from}) =>
    _rule(site, SiteRoute.server, id: id, target: target, from: from);

SitePlan _plan(
  List<SiteRule> rules, {
  SiteOutbounds? outbounds,
  List<FrozenRule> frozen = const [],
  bool isMobile = false,
  bool isCustom = false,
  Set<String> listed = const {},
  Map<String, String> picks = const {},
}) => planSiteRules(
  SiteRules(rules: rules, frozen: frozen),
  listed: listed,
  profileId: _profile,
  outbounds: outbounds ?? _outbounds,
  isMobile: isMobile,
  isCustom: isCustom,
  picks: picks,
);

List<String> _shown(List<SiteLine> lines) => [
  for (final line in lines)
    withoutBrowsers(
      [
        line.head,
        line.end,
        if (line.tail.isNotEmpty) line.tail,
        if (line.exposedOnly) '(exposed)',
      ].join(' '),
    ),
];

SiteRuleStatus? _statusOf(SitePlan plan, SiteRule rule) =>
    plan.states[rule.id]?.status;

void main() {
  test('without a rule there is no plan', () {
    final plan = _plan(const []);
    expect(plan.isEmpty, isTrue);
    expect(plan.toJson(), isEmpty);
    expect(needsSiteOutbounds(const SiteRules(), _profile), isFalse);
  });

  group('each way has its lines', () {
    for (final (to, desktop, phone) in [
      (
        SiteRoute.block,
        ['DOMAIN-SUFFIX,a.example refuse'],
        ['DOMAIN-SUFFIX,a.example refuse'],
      ),
      (
        SiteRoute.home,
        [
          'DOMAIN-SUFFIX,a.example home',
          'DOMAIN-SUFFIX,a.example udp',
          'DOMAIN-SUFFIX,a.example refuse',
        ],
        [
          'DOMAIN-SUFFIX,a.example home',
          'DOMAIN-SUFFIX,a.example udp',
          'DOMAIN-SUFFIX,a.example refuse',
        ],
      ),
      (
        SiteRoute.direct,
        ['$_loaded,(browsers)) direct', '$_asked,(browsers)) refuse'],
        [
          'PROCESS-NAME-WILDCARD,claude* guard',
          'PROCESS-NAME-WILDCARD,com.anthropic.* guard',
          '$_loaded) direct',
          '$_asked) refuse',
        ],
      ),
    ]) {
      test(to.name, () {
        final rules = [_rule('a.example', to)];
        expect(_shown(_plan(rules).site), desktop);
        expect(_shown(_plan(rules, isMobile: true).site), phone);
        expect(_plan(rules).groups, isEmpty);
      });
    }

    test('server', () {
      for (final isMobile in [true, false]) {
        final plan = _plan([
          _toServer('a.example', const SiteTarget('东京')),
          _toServer('b.example', const SiteTarget('东京')),
          _toServer('c.example', const SiteTarget('选择')),
        ], isMobile: isMobile);
        expect(_shown(plan.site), [
          'DOMAIN-SUFFIX,c.example g1',
          'DOMAIN-SUFFIX,c.example refuse',
          'DOMAIN-SUFFIX,b.example g2',
          'DOMAIN-SUFFIX,b.example refuse',
          'DOMAIN-SUFFIX,a.example g2',
          'DOMAIN-SUFFIX,a.example refuse',
        ]);
        expect(plan.groups.map((group) => group.toJson()), [
          {'id': 'g1', 'of': 'group', 'name': '选择'},
          {'id': 'g2', 'of': 'server', 'name': '东京'},
        ]);
      }
    });

    test('one site alone', () {
      final plan = _plan([_rule('b.a.example', SiteRoute.block, exact: true)]);
      expect(_shown(plan.site), ['DOMAIN,b.a.example refuse']);
    });

    group('a domain alone', () {
      const direct = ['www.a.example', 'a.example'];

      test('has its www along', () {
        final plan = _plan([_rule('a.example', SiteRoute.direct, exact: true)]);
        expect(plan.directSites, direct);
        expect(
          _shown(_plan([_rule('a.example', SiteRoute.home, exact: true)]).site),
          [
            for (final site in direct)
              for (final end in ['home', 'udp', 'refuse']) 'DOMAIN,$site $end',
          ],
        );
      });

      test('leaves it to a rule that names it', () {
        final own = _rule('a.example', SiteRoute.direct, id: 1, exact: true);
        for (final exact in [true, false]) {
          final www = _rule('www.a.example', SiteRoute.block, exact: exact);
          expect(_plan([own, www]).directSites, ['a.example']);
          expect(_plan([www, own]).directSites, ['a.example']);
        }
        for (final idle in [
          _rule('www.a.example', SiteRoute.direct, from: 1, confirmed: false),
          _rule(
            'www.a.example',
            SiteRoute.block,
            scope: const SiteScope.only({91}),
          ),
        ]) {
          expect(_plan([own, idle]).directSites, direct);
        }
      });

      test('takes it from a wider rule, which keeps the other sites', () {
        final plan = _plan([
          _rule('a.example', SiteRoute.block),
          _rule('a.example', SiteRoute.home, exact: true),
        ]);
        expect(
          [
            for (final line in plan.site)
              if (line.end != SiteEnd.udp && line.end != SiteEnd.refuse)
                line.head,
          ],
          [for (final site in direct) 'DOMAIN,$site'],
        );
        expect(_shown(plan.site).last, 'DOMAIN-SUFFIX,a.example refuse');
      });

      test('stays alone in a rule of an older version', () {
        final plan = _plan([
          _rule('a.example', SiteRoute.direct, exact: true, from: 1),
        ]);
        expect(plan.directSites, ['a.example']);
      });
    });

    test('an address', () {
      final plan = _plan([
        _rule('203.0.113.7', SiteRoute.block, exact: true),
        _rule('198.51.100.0/24', SiteRoute.home),
      ]);
      expect(_shown(plan.site), [
        'IP-CIDR,203.0.113.7/32 refuse no-resolve',
        'IP-CIDR,198.51.100.0/24 home no-resolve',
        'IP-CIDR,198.51.100.0/24 udp no-resolve',
        'IP-CIDR,198.51.100.0/24 refuse no-resolve',
      ]);
    });
  });

  test('the narrower is asked first', () {
    final plan = _plan([
      _rule('203.0.113.0/24', SiteRoute.block),
      _rule('example.com', SiteRoute.block),
      _rule('203.0.113.7', SiteRoute.block),
      _rule('a.example.com', SiteRoute.block),
      _rule('203.0.0.0/16', SiteRoute.block),
      _rule('example.com', SiteRoute.block, exact: true),
      _rule('b.a.example.com', SiteRoute.block),
    ]);
    expect(
      [for (final line in plan.site) line.head],
      [
        'DOMAIN-SUFFIX,b.a.example.com',
        'DOMAIN,www.example.com',
        'DOMAIN-SUFFIX,a.example.com',
        'DOMAIN,example.com',
        'DOMAIN-SUFFIX,example.com',
        'IP-CIDR,203.0.113.7/32',
        'IP-CIDR,203.0.113.0/24',
        'IP-CIDR,203.0.0.0/16',
      ],
    );
  });

  test('of several rules for one site the newest somebody made counts', () {
    final old = _rule('a.example', SiteRoute.block, id: 9, from: 1);
    final own = _rule('a.example', SiteRoute.home, id: 2);
    final earlier = _rule('a.example', SiteRoute.direct, id: 1);
    final plan = _plan([old, earlier, own]);
    expect(_shown(plan.site).first, 'DOMAIN-SUFFIX,a.example home');
    expect(plan.site, hasLength(3));
    expect(plan.directSites, isEmpty);
    expect(_statusOf(plan, old), SiteRuleStatus.elsewhere);
    expect(_statusOf(plan, earlier), SiteRuleStatus.elsewhere);
  });

  test('what does not count has no lines', () {
    final waiting = _rule(
      'a.example',
      SiteRoute.direct,
      from: 1,
      confirmed: false,
    );
    final other = _rule(
      'b.example',
      SiteRoute.block,
      scope: const SiteScope.only({91}),
    );
    final except = _rule(
      'c.example',
      SiteRoute.block,
      scope: const SiteScope.except({_profile}),
    );
    final plan = _plan([waiting, other, except]);
    expect(plan.isEmpty, isTrue);
    expect(plan.directSites, isEmpty);
    expect(_statusOf(plan, waiting), SiteRuleStatus.needsConfirm);
    expect(_statusOf(plan, other), SiteRuleStatus.elsewhere);
    expect(_statusOf(plan, except), SiteRuleStatus.elsewhere);
  });

  test('a profile filled in by hand takes only what somebody made since', () {
    final rules = [
      _rule('a.example', SiteRoute.block, from: 1),
      _rule('b.example', SiteRoute.block),
    ];
    final frozen = [
      const FrozenRule(
        id: 50,
        head: 'PROCESS-NAME,foo',
        to: SiteRoute.server,
        target: SiteTarget('东京'),
        from: 2,
      ),
    ];
    final plan = _plan(rules, frozen: frozen, isCustom: true);
    expect(_shown(plan.site), ['DOMAIN-SUFFIX,b.example refuse']);
    expect(plan.frozen, isEmpty);
    expect(plan.states[50]?.status, SiteRuleStatus.elsewhere);
    final all = SiteRules(rules: rules, frozen: frozen);
    expect(needsSiteOutbounds(all, _profile, isCustom: true), isFalse);
    expect(needsSiteOutbounds(all, _profile), isTrue);
  });

  test('servers are read only for a rule that counts and names one', () {
    bool needs(SiteRule rule) =>
        needsSiteOutbounds(SiteRules(rules: [rule]), _profile);

    const target = SiteTarget('东京');
    expect(needs(_rule('a.example', SiteRoute.home)), isFalse);
    expect(needs(_toServer('a.example', target)), isTrue);
    expect(
      needs(
        _rule('a.example', SiteRoute.server, target: target, confirmed: false),
      ),
      isFalse,
    );
    expect(
      needs(
        _rule(
          'a.example',
          SiteRoute.server,
          target: target,
          scope: const SiteScope.only({91}),
        ),
      ),
      isFalse,
    );
  });

  group('a server is found', () {
    SitePlan planFor(
      SiteTarget target, {
      SiteOutbounds? outbounds,
      int? from,
    }) => _plan([
      _toServer('a.example', target, id: 1, from: from),
    ], outbounds: outbounds);

    void expectHome(SitePlan plan, {bool exposedOnly = false}) {
      final mark = exposedOnly ? ' (exposed)' : '';
      expect(_shown(plan.site), [
        'DOMAIN-SUFFIX,a.example home$mark',
        'DOMAIN-SUFFIX,a.example udp$mark',
        'DOMAIN-SUFFIX,a.example refuse$mark',
      ]);
      expect(plan.groups, isEmpty);
      expect(plan.learned, isEmpty);
    }

    void expectBlocked(SitePlan plan, SiteRuleStatus status) {
      expect(_shown(plan.site), ['DOMAIN-SUFFIX,a.example refuse']);
      expect(plan.groups, isEmpty);
      expect(plan.states[1]?.status, status);
    }

    test('by name, which is kept with what it is', () {
      final plan = planFor(const SiteTarget('东京'));
      expect(plan.groups.single.name, '东京');
      expect(plan.states[1]?.status, SiteRuleStatus.active);
      expect(plan.states[1]?.server, '东京');
      expect(plan.learned, {
        1: const SiteTarget(
          '东京',
          profile: _profile,
          print: 'hysteria2|东京.example|443',
        ),
      });
      expect(planFor(plan.learned[1]!).learned, isEmpty);
    });

    test('by what it is once it was renamed', () {
      final plan = planFor(
        const SiteTarget(
          '旧名字',
          profile: _profile,
          print: 'hysteria2|东京.example|443',
        ),
      );
      expect(plan.groups.single.name, '东京');
      expect(plan.learned[1]?.name, '东京');
    });

    test('by name when several are the same by what they are', () {
      const twin = (
        name: '东京 B',
        type: 'hysteria2',
        server: '东京.example',
        port: 443,
      );
      final plan = planFor(
        const SiteTarget(
          '首尔',
          profile: _profile,
          print: 'hysteria2|东京.example|443',
        ),
        outbounds: SiteOutbounds(servers: [..._outbounds.servers, twin]),
      );
      expect(plan.groups.single.name, '首尔');
      expect(plan.learned[1]?.print, 'hysteria2|首尔.example|443');
    });

    test('by its second name, which stays the second', () {
      final plan = planFor(const SiteTarget('走了的', or: '东京'));
      expect(plan.groups.single.name, '东京');
      expect(
        plan.learned[1],
        const SiteTarget('走了的', or: '东京', profile: _profile),
      );
    });

    test('by its first name before its second', () {
      final plan = planFor(const SiteTarget('首尔', or: '东京'));
      expect(plan.groups.single.name, '首尔');
      expect(plan.learned[1]?.or, '东京');
    });

    test('in another profile, which changes nothing in the rule', () {
      final plan = planFor(const SiteTarget('东京', profile: 91));
      expect(plan.groups.single.name, '东京');
      expect(plan.learned, isEmpty);
    });

    test('as a group before a server of the same name', () {
      final plan = planFor(
        const SiteTarget('东京'),
        outbounds: SiteOutbounds(
          servers: _outbounds.servers,
          groups: [
            _group('东京', ['首尔']),
          ],
        ),
      );
      expect(plan.groups.single.of, SiteGroupKind.group);
      expect(plan.learned[1]?.print, isNull);
      expect(plan.learned[1]?.profile, _profile);
    });

    test('as a group that gets its servers later', () {
      final plan = planFor(
        const SiteTarget('自动'),
        outbounds: SiteOutbounds(
          groups: [_group('自动', const [], type: 'url-test', runtime: true)],
        ),
      );
      expect(plan.groups.single.of, SiteGroupKind.group);
    });

    test('and one that only refuses refuses', () {
      for (final outbounds in [
        SiteOutbounds(servers: [_server('拒绝', type: 'reject')]),
        SiteOutbounds(servers: [_server('拒绝', type: 'Reject-Drop')]),
        SiteOutbounds(
          groups: [
            _group('拒绝', ['REJECT', 'DIRECT']),
          ],
        ),
      ]) {
        expectBlocked(
          planFor(const SiteTarget('拒绝'), outbounds: outbounds),
          SiteRuleStatus.active,
        );
      }
    });

    test('and one that leaves directly is not used', () {
      for (final outbounds in [
        for (final type in concordServerlessTypes)
          if (!type.startsWith('reject'))
            SiteOutbounds(servers: [_server('东京', type: type)]),
        SiteOutbounds(servers: [_server('东京', type: 'Direct')]),
        SiteOutbounds(
          servers: [
            _server('东京'),
            _server('东京', type: 'direct'),
          ],
        ),
        SiteOutbounds(
          groups: [
            _group('东京', ['DIRECT', '里层']),
            _group('里层', ['DIRECT']),
          ],
        ),
        SiteOutbounds(groups: [_group('东京', const [])]),
        SiteOutbounds(
          groups: [
            _group('东京', ['东京']),
          ],
        ),
      ]) {
        final fresh = planFor(const SiteTarget('东京'), outbounds: outbounds);
        expectHome(fresh);
        expect(fresh.states[1]?.status, SiteRuleStatus.onlyDirect);
        expect(fresh.states[1]?.blocked, isFalse);

        final once = planFor(
          const SiteTarget('东京', profile: _profile),
          outbounds: outbounds,
        );
        expectBlocked(once, SiteRuleStatus.onlyDirect);
        expect(once.states[1]?.blocked, isTrue);

        expectHome(
          planFor(const SiteTarget('东京'), outbounds: outbounds, from: 1),
          exposedOnly: true,
        );
      }
    });

    test('and one that turned direct does not fall back to another', () {
      final plan = planFor(const SiteTarget('直连', or: '东京'));
      expectHome(plan);
      expect(plan.states[1]?.status, SiteRuleStatus.onlyDirect);
    });

    test('and a name the app keeps for itself is none', () {
      for (final name in concordReservedProxyNames) {
        final plan = planFor(
          SiteTarget(name),
          outbounds: SiteOutbounds(
            servers: [_server(name)],
            groups: [
              _group(name, ['首尔']),
            ],
          ),
        );
        expectHome(plan);
      }
    });

    test('or blocks once it was there and left', () {
      final plan = planFor(
        const SiteTarget('走了的', profile: _profile, print: 'vless|x|1'),
      );
      expectBlocked(plan, SiteRuleStatus.serverGone);
      expect(plan.states[1]?.blocked, isTrue);
      expect(plan.states[1]?.server, '走了的');
    });

    test('or follows Home when it never was', () {
      for (final profile in [null, 91]) {
        final target = SiteTarget('走了的', profile: profile);
        final plan = planFor(target);
        expectHome(plan);
        expect(plan.states[1]?.status, SiteRuleStatus.followsHome);
        expect(plan.states[1]?.waiting, isFalse);
        expectHome(planFor(target, from: 1), exposedOnly: true);
      }
    });

    test('or may still show up among nested servers', () {
      const nested = SiteOutbounds(nested: true);
      final fresh = planFor(const SiteTarget('东京'), outbounds: nested);
      expectHome(fresh);
      expect(fresh.states[1]?.waiting, isTrue);

      final other = planFor(
        const SiteTarget('东京', profile: 91),
        outbounds: nested,
      );
      expectHome(other);
      expect(other.states[1]?.waiting, isFalse);

      final once = planFor(
        const SiteTarget('东京 (1)`.*', profile: _profile),
        outbounds: nested,
      );
      expect(_shown(once.site), [
        'DOMAIN-SUFFIX,a.example g1',
        'DOMAIN-SUFFIX,a.example refuse',
      ]);
      expect(once.learned, isEmpty);
      final group = once.groups.single;
      expect(group.of, SiteGroupKind.nested);
      expect(group.filter, isNot(contains('`')));
      final filter = RegExp(group.filter);
      expect(filter.hasMatch('东京 (1)`.*'), isTrue);
      expect(filter.hasMatch('东京 (1)`.* 2'), isFalse);
      expect(filter.hasMatch('东京 1'), isFalse);
    });
  });

  group('a rule of an older version', () {
    SitePlan planFor(
      String name, {
      SiteOutbounds? outbounds,
      bool isMobile = false,
    }) => _plan(
      [_toServer('a.example', SiteTarget(name), id: 1, from: 7)],
      outbounds: outbounds,
      isMobile: isMobile,
    );

    test('that names the default is written only where it was', () {
      for (final name in ['首尔', '选择']) {
        final plan = planFor(name);
        expect(_shown(plan.site), [
          'DOMAIN-SUFFIX,a.example g1 (exposed)',
          'DOMAIN-SUFFIX,a.example refuse (exposed)',
        ]);
        expect(plan.states[1]?.status, SiteRuleStatus.followsDefault);
        expect(plan.states[1]?.server, name);
        expect(plan.learned, isEmpty);
        expect(planFor(name, isMobile: true).site, isEmpty);
        expect(planFor(name, isMobile: true).groups, isEmpty);
      }
    });

    test('that names any other server is written everywhere', () {
      final plan = planFor('东京');
      expect(_shown(plan.site), [
        'DOMAIN-SUFFIX,a.example g1',
        'DOMAIN-SUFFIX,a.example refuse',
      ]);
      expect(plan.learned[1]?.profile, _profile);
    });

    test('that somebody made their own is written everywhere', () {
      final plan = _plan([
        _toServer('a.example', const SiteTarget('首尔'), id: 1),
      ]);
      expect(plan.states[1]?.status, SiteRuleStatus.active);
      expect(plan.site.every((line) => !line.exposedOnly), isTrue);
    });

    test('follows the group it names to where that leads first', () {
      SiteOutbounds outboundsWith(SiteServerGroup group) => SiteOutbounds(
        servers: _outbounds.servers,
        groups: [..._outbounds.groups, group],
        matchTarget: _outbounds.matchTarget,
      );

      SiteRuleStatus? statusWith(SiteServerGroup group) =>
          planFor('组', outbounds: outboundsWith(group)).states[1]?.status;

      expect(
        statusWith(_group('组', ['选择', '东京'])),
        SiteRuleStatus.followsDefault,
      );
      expect(
        statusWith(_group('组', ['首尔'], type: 'url-test')),
        SiteRuleStatus.active,
      );
      expect(
        statusWith(_group('组', ['首尔'], excludes: true)),
        SiteRuleStatus.active,
      );
      expect(statusWith(_group('组', ['REJECT', '首尔'])), SiteRuleStatus.active);
      for (final other in ['首尔', 'REJECT']) {
        expect(
          statusWith(_group('组', ['DIRECT', other])),
          SiteRuleStatus.onlyDirect,
        );
      }
    });

    test('for a group that starts direct is refused where somebody had it', () {
      SitePlan planWith(
        List<String> members, {
        String? pick,
        bool isMobile = false,
      }) => _plan(
        [_toServer('a.example', const SiteTarget('组'), id: 1, from: 7)],
        frozen: const [
          FrozenRule(
            id: 2,
            head: 'DOMAIN-KEYWORD,b',
            to: SiteRoute.server,
            target: SiteTarget('组'),
            from: 8,
          ),
        ],
        outbounds: SiteOutbounds(
          servers: _outbounds.servers,
          groups: [..._outbounds.groups, _group('组', members)],
          matchTarget: _outbounds.matchTarget,
        ),
        isMobile: isMobile,
        picks: {'组': ?pick},
      );

      for (final members in [
        ['DIRECT', 'REJECT'],
        ['DIRECT', '东京', 'REJECT'],
      ]) {
        for (final (pick, site, frozen) in [
          (null, 'home', 'home'),
          ('DIRECT', 'home', 'home'),
          ('走了的', 'home', 'home'),
          ('REJECT', 'refuse', 'reject'),
        ]) {
          final plan = planWith(members, pick: pick);
          expect(
            _shown(plan.site).first,
            'DOMAIN-SUFFIX,a.example $site (exposed)',
          );
          expect(_shown(plan.frozen), ['DOMAIN-KEYWORD,b $frozen (exposed)']);
          for (final state in plan.states.values) {
            expect(state.status, SiteRuleStatus.onlyDirect);
            expect(state.blocked, isFalse);
          }
          expect(planWith(members, pick: pick, isMobile: true).isEmpty, isTrue);
        }
      }
    });
  });

  group('what checks the address', () {
    test('never goes direct', () {
      final rule = _rule('a.claude.ai', SiteRoute.direct);
      for (final isMobile in [true, false]) {
        final plan = _plan([rule], isMobile: isMobile);
        expect(_shown(plan.site).first, 'DOMAIN-SUFFIX,a.claude.ai guard');
        expect(plan.directSites, isEmpty);
        expect(_statusOf(plan, rule), SiteRuleStatus.directRefused);
      }
    });

    const guarded = [
      'DOMAIN-SUFFIX,challenges.cloudflare.com guard',
      'DOMAIN-SUFFIX,challenges.cloudflare.com udp',
      'DOMAIN-SUFFIX,challenges.cloudflare.com refuse',
    ];

    test('stays apart from a wider rule that is direct', () {
      final plan = _plan([_rule('cloudflare.com', SiteRoute.direct)]);
      expect(_shown(plan.site).take(3), guarded);
      expect(plan.site, hasLength(5));
    });

    test('stays apart from any wider rule on a phone', () {
      for (final to in [SiteRoute.home, SiteRoute.block, SiteRoute.direct]) {
        final plan = _plan([_rule('cloudflare.com', to)], isMobile: true);
        expect(_shown(plan.site).take(3), guarded, reason: to.name);
      }
      expect(
        _plan([_rule('cloudflare.com', SiteRoute.block)]).site,
        hasLength(1),
      );
    });

    test('goes where a rule of its own says', () {
      final plan = _plan([
        _rule('cloudflare.com', SiteRoute.direct),
        _rule('challenges.cloudflare.com', SiteRoute.block),
      ], isMobile: true);
      expect(
        plan.site.where((line) => line.end == SiteEnd.guard),
        everyElement(
          isA<SiteLine>().having(
            (line) => line.head,
            'head',
            contains('PROCESS'),
          ),
        ),
      );
      expect(plan.site.first.end, SiteEnd.refuse);
    });

    test('stays apart even when its own rule would be left out', () {
      final plan = _plan([
        _rule('cloudflare.com', SiteRoute.direct),
        _toServer(
          'challenges.cloudflare.com',
          const SiteTarget('走了的'),
          from: 1,
        ),
      ]);
      expect(
        _shown(plan.site).first,
        'DOMAIN-SUFFIX,challenges.cloudflare.com home',
      );
    });

    test('is left alone by a rule for one site', () {
      final plan = _plan([
        _rule('cloudflare.com', SiteRoute.direct, exact: true),
      ]);
      expect(plan.directSites, ['www.cloudflare.com', 'cloudflare.com']);
      expect(plan.site, hasLength(4));
    });
  });

  test('on a phone the apps that check go ahead of the first direct rule', () {
    final plan = _plan([
      _rule('b.a.example', SiteRoute.block),
      _rule('a.example', SiteRoute.direct),
      _rule('b.example', SiteRoute.direct),
    ], isMobile: true);
    expect(
      [for (final line in plan.site) line.end],
      ['refuse', 'guard', 'guard', 'direct', 'refuse', 'direct', 'refuse'],
    );
  });

  test('a rule left out does not hand its site to a wider direct one', () {
    for (final isMobile in [true, false]) {
      for (final name in ['走了的', '首尔', '直连']) {
        final plan = _plan([
          _rule('a.example', SiteRoute.direct),
          _toServer('b.a.example', SiteTarget(name), from: 1),
        ], isMobile: isMobile);
        final first = plan.site.first;
        expect(first.head, 'DOMAIN-SUFFIX,b.a.example', reason: name);
        expect(first.end, isNot(SiteEnd.direct), reason: name);
        expect(first.exposedOnly, isFalse, reason: name);
      }
    }
  });

  test('a host full of other sites and an address never go direct', () {
    for (final site in ['cloudfront.net', '203.0.113.7']) {
      final rule = _rule(site, SiteRoute.direct);
      final plan = _plan([rule]);
      expect(plan.site.first.end, SiteEnd.home, reason: site);
      expect(_statusOf(plan, rule), SiteRuleStatus.directRefused);
    }
  });

  test('whatever the rules, only a site somebody sent direct goes direct', () {
    const sites = [
      'example.com',
      'a.example.com',
      'b.a.example.com',
      'cloudflare.com',
      'challenges.cloudflare.com',
      'claude.ai',
      'cloudfront.net',
      'x.cloudfront.net',
    ];
    const names = ['首尔', '东京', '选择', '直连', '走了的'];
    final random = Random(1);
    T pick<T>(List<T> values) => values[random.nextInt(values.length)];

    SiteRule ruleAt(int id) {
      final to = pick(SiteRoute.values);
      return _rule(
        pick(sites),
        to,
        id: id,
        target: to == SiteRoute.server
            ? SiteTarget(pick(names), profile: pick([null, 91, _profile]))
            : null,
        exact: random.nextBool(),
        scope: pick(const [
          SiteScope.all(),
          SiteScope.all(),
          SiteScope.only({91}),
          SiteScope.except({91}),
        ]),
        from: pick([null, 7]),
        confirmed: random.nextInt(4) > 0,
      );
    }

    bool takes(String head, String host) {
      final condition = RegExp(
        r'(DOMAIN(?:-SUFFIX)?),([^,)]+)',
      ).firstMatch(head);
      return condition != null &&
          (condition[1] == 'DOMAIN'
              ? condition[2] == host
              : isSiteUnder(host, condition[2]!));
    }

    for (var round = 0; round < 5000; round++) {
      final rules = [
        for (var id = 1; id <= 1 + random.nextInt(6); id++) ruleAt(id),
      ];
      for (final isMobile in [true, false]) {
        final plan = _plan(rules, isMobile: isMobile);
        for (final exposed in [if (!isMobile) true, false]) {
          for (final host in [...sites, 'z.b.a.example.com', 'z.claude.ai']) {
            final line = plan.site.firstWhereOrNull(
              (line) =>
                  (exposed || !line.exposedOnly) && takes(line.head, host),
            );
            if (line?.end != SiteEnd.direct) {
              continue;
            }
            final closest =
                rules
                    .where(
                      (rule) =>
                          rule.confirmed &&
                          rule.scope.holds(_profile) &&
                          (rule.exact
                              ? rule.site == host
                              : isSiteUnder(host, rule.site)),
                    )
                    .toList()
                  ..sort((a, b) {
                    final labels =
                        b.site.split('.').length - a.site.split('.').length;
                    return labels != 0
                        ? labels
                        : (a.exact ? 0 : 1) - (b.exact ? 0 : 1);
                  });
            final best = closest.where(
              (rule) =>
                  rule.isSameSite(closest.first) &&
                  (rule.from == null ||
                      closest.every(
                        (other) =>
                            other.from != null ||
                            !other.isSameSite(closest.first),
                      )),
            );
            expect(
              best.any((rule) => rule.to == SiteRoute.direct),
              isTrue,
              reason: '$host by $line of $rules',
            );
            expect(
              concordSafeguardedDomains.any(
                (domain) => isSiteUnder(host, domain),
              ),
              isFalse,
              reason: '$host by $line of $rules',
            );
          }
        }
      }
    }
  });

  test('direct sites are told to the DNS as they were asked for', () {
    final plan = _plan([
      _rule('a.example', SiteRoute.direct),
      _rule('www.b.example', SiteRoute.direct, exact: true),
      _rule('c.example', SiteRoute.home),
    ]);
    expect(plan.directSites, ['www.b.example', '+.a.example']);
  });

  group('a frozen rule', () {
    SitePlan planFor(
      SiteRoute to, {
      SiteTarget? target,
      String tail = '',
      bool isMobile = false,
      String head = 'PROCESS-NAME,foo.exe',
    }) => _plan(
      const [],
      frozen: [
        FrozenRule(
          id: 1,
          head: head,
          tail: tail,
          to: to,
          target: target,
          from: 7,
        ),
      ],
      isMobile: isMobile,
    );

    const program = r'PROCESS-NAME-REGEX,(?i)^foo\.exe$';

    test('has one line', () {
      expect(_shown(planFor(SiteRoute.block).frozen), ['$program reject']);
      expect(_shown(planFor(SiteRoute.block, tail: 'src,no-resolve').frozen), [
        '$program reject src,no-resolve',
      ]);
      for (final name in ['东京', '首尔']) {
        final plan = planFor(SiteRoute.server, target: SiteTarget(name));
        expect(_shown(plan.frozen), ['$program g1']);
        expect(plan.groups.single.name, name);
        expect(plan.learned, isEmpty);
        expect(plan.site, isEmpty);
      }
    });

    test('follows Home where it did when its server is missing', () {
      for (final (name, status) in [
        ('走了的', SiteRuleStatus.followsHome),
        ('直连', SiteRuleStatus.onlyDirect),
      ]) {
        for (final profile in [null, _profile]) {
          final target = SiteTarget(name, profile: profile);
          final plan = planFor(SiteRoute.server, target: target);
          expect(_shown(plan.frozen), ['$program home (exposed)']);
          expect(plan.states[1]?.status, status);
          expect(plan.states[1]?.blocked, isFalse);
          expect(
            planFor(SiteRoute.server, target: target, isMobile: true).frozen,
            isEmpty,
          );
        }
      }
    });

    test('stays as it was written on a phone, whose Core goes by it', () {
      for (final head in ['PROCESS-NAME,foo.exe', 'DSCP,46']) {
        final plan = planFor(SiteRoute.block, head: head, isMobile: true);
        expect(_shown(plan.frozen), ['$head reject']);
        expect(plan.states[1]?.status, SiteRuleStatus.active);
      }
    });

    test('is left out, and said so, where a computer cannot go by it', () {
      for (final target in [null, const SiteTarget('东京')]) {
        final plan = planFor(
          target == null ? SiteRoute.block : SiteRoute.server,
          target: target,
          head: 'DSCP,46',
        );
        expect(plan.frozen, isEmpty);
        expect(plan.groups, isEmpty);
        expect(plan.states[1]?.status, SiteRuleStatus.unsupported);
        expect(plan.states[1]?.blocked, isFalse);
      }
    });

    test('is left out of a profile without the list it goes by', () {
      for (final head in [
        'RULE-SET,ads',
        'AND,((RULE-SET,ads),(NETWORK,UDP))',
      ]) {
        for (final isMobile in [false, true]) {
          SitePlan planWith(Object? lists) => _plan(
            const [],
            frozen: [FrozenRule(id: 1, head: head, to: SiteRoute.block)],
            isMobile: isMobile,
            listed: siteRuleListsOf({'rule-providers': lists}),
          );
          expect(_shown(planWith({'ads': const {}}).frozen), ['$head reject']);
          for (final lists in [
            null,
            'ads',
            {'other': const {}},
          ]) {
            final plan = planWith(lists);
            expect(plan.isEmpty, isTrue);
            expect(plan.states[1]?.status, SiteRuleStatus.unsupported);
          }
        }
      }
    });
  });

  test('lines are rendered with the names of the Core', () {
    final lines = [
      _plan([_rule('203.0.113.7', SiteRoute.home)]).site,
      _plan([_toServer('a.example', const SiteTarget('首尔'), from: 1)]).site,
    ].expand((lines) => lines).toList();
    String? nameOf(String end) => switch (end) {
      SiteEnd.home => 'Myntra',
      SiteEnd.udp => null,
      SiteEnd.refuse => 'REJECT',
      _ => 'Hidden $end',
    };
    expect(renderSiteLines(lines, exposed: false, nameOf: nameOf), [
      'IP-CIDR,203.0.113.7/32,Myntra,no-resolve',
      'IP-CIDR,203.0.113.7/32,REJECT,no-resolve',
    ]);
    expect(renderSiteLines(lines, exposed: true, nameOf: nameOf).skip(2), [
      'DOMAIN-SUFFIX,a.example,Hidden g1',
      'DOMAIN-SUFFIX,a.example,REJECT',
    ]);
  });

  test('a plan reaches the Core whole', () {
    final plan = _plan(
      [
        _rule('203.0.113.7', SiteRoute.home),
        _rule('b.example', SiteRoute.direct),
        _toServer('a.example', const SiteTarget('东京'), from: 1),
        _toServer('c.example', const SiteTarget('走了的'), from: 2),
      ],
      frozen: [
        const FrozenRule(
          id: 90,
          head: 'IP-CIDR,203.0.113.0/24',
          tail: 'src',
          to: SiteRoute.block,
          from: 3,
        ),
      ],
    );
    final json = jsonDecode(jsonEncode(plan.toJson())) as Map<String, Object?>;
    final read = SitePlan.fromJson(json);
    expect(read.site, plan.site);
    expect(read.frozen, plan.frozen);
    expect(read.directSites, plan.directSites);
    expect(read.toJson(), plan.toJson());
    expect(json.keys, ['site', 'frozen', 'groups', 'direct']);
  });
}

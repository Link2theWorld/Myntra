import 'dart:io';

import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/common/site_rule_store.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/site_rules.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' show join;

const _profile = 88;
const _tokyo = SiteTarget('东京', profile: _profile);

TrackerInfo _connection(
  String host, {
  String ip = '',
  String network = 'tcp',
  String port = '443',
  String process = 'Google Chrome Helper',
  String leftBy = '东京',
  ConnectionFailure? failure,
  String rule = '',
  String payload = '',
}) => TrackerInfo(
  id: host,
  start: DateTime(2027),
  metadata: Metadata(
    host: host,
    destinationIP: ip,
    network: network,
    destinationPort: port,
    process: process,
  ),
  chains: [leftBy],
  rule: rule,
  rulePayload: payload,
  failure: failure,
);

void main() {
  late Directory home;
  late SiteRuleStore store;
  late ProviderContainer container;

  ProviderContainer openApp() {
    final opened = ProviderContainer(
      overrides: [
        siteRuleKeeperProvider.overrideWithValue(store),
        currentProfileIdProvider.overrideWithBuild((_, _) => _profile),
      ],
    );
    addTearDown(opened.dispose);
    return opened;
  }

  setUp(() {
    home = Directory.systemTemp.createTempSync('myntra-site-rules-');
    store = SiteRuleStore(() async => home.path);
    addTearDown(() async {
      await store.load();
      home.deleteSync(recursive: true);
    });
    container = openApp();
  });

  SiteRuleList list() => container.read(siteRuleListProvider.notifier);
  SiteRulesState state() => container.read(siteRuleListProvider);
  List<SiteRule> rules() => state().rules.rules;

  Future<SiteRules> saved() async => (await store.load()).rules;

  test('there are no rules before any file is read', () {
    expect(state().rules.isEmpty, isTrue);
    expect(state().damaged || state().lostBlock || state().notSaved, isFalse);
    expect(home.listSync(), isEmpty);
  });

  test('a rule shows at once and is there the next time', () async {
    list().add('example.com', SiteRoute.server, target: _tokyo);
    list().add('ads.example', SiteRoute.block, exact: true);
    expect(rules().map((rule) => rule.site), ['example.com', 'ads.example']);
    expect(await saved(), state().rules);

    final shown = state().rules;
    container = openApp();
    await list().load();
    expect(state().rules, shown);
    expect(state().damaged, isFalse);
  });

  test('a rule for the same site takes the place of the last', () {
    list().add('example.com', SiteRoute.block);
    list().add('example.com', SiteRoute.home);
    expect(rules().single.to, SiteRoute.home);
  });

  test('another way can be chosen for a rule, which is then their own', () {
    list().replace(
      const SiteRules(
        rules: [
          SiteRule(id: 1, site: 'a.example', to: SiteRoute.block, from: 7),
        ],
      ),
    );
    list().choose(1, SiteRoute.server, target: _tokyo);
    expect(rules().single.target, _tokyo);
    expect(rules().single.from, isNull);
    expect(list().choose(9, SiteRoute.home), isNull);
  });

  test('a rule that waits counts once somebody confirms it', () {
    list().replace(
      const SiteRules(
        rules: [
          SiteRule(
            id: 1,
            site: 'a.example',
            to: SiteRoute.direct,
            from: 7,
            confirmed: false,
          ),
        ],
      ),
    );
    final change = list().confirm(1)!;
    expect(rules().single.confirmed, isTrue);
    expect(rules().single.from, isNull);
    expect(list().confirm(9), isNull);
    list().undo(change);
    expect(rules().single.confirmed, isFalse);
    expect(rules().single.from, 7);
  });

  test('only the last change is taken back, once', () async {
    final first = list().add('a.example', SiteRoute.block);
    final second = list().add('a.example', SiteRoute.home);
    list().undo(first);
    expect(rules().single.to, SiteRoute.home);
    list().undo(second);
    expect(rules().single.to, SiteRoute.block);
    list().undo(second);
    expect(rules().single.to, SiteRoute.block);

    list().undo(list().remove({1}));
    expect(rules(), hasLength(1));
    expect(await saved(), state().rules);
  });

  test('a deleted profile is forgotten', () async {
    list().replace(
      const SiteRules(
        rules: [
          SiteRule(
            id: 1,
            site: 'a.example',
            to: SiteRoute.block,
            scope: SiteScope.only({_profile}),
          ),
          SiteRule(
            id: 2,
            site: 'b.example',
            to: SiteRoute.server,
            target: _tokyo,
          ),
        ],
        scripts: [HeldScript(_profile)],
      ),
    );
    list().forgetProfile(_profile);
    expect(rules().single.target, const SiteTarget('东京'));
    expect(state().rules.scripts, isEmpty);
    expect(await saved(), state().rules);
  });

  test('a profile that had a script can be released', () {
    list().replace(
      const SiteRules(scripts: [HeldScript(_profile), HeldScript(91)]),
    );
    list().release(_profile);
    expect(state().rules.scripts, const [
      HeldScript(_profile, released: true),
      HeldScript(91),
    ]);
  });

  test('what a file lost is told', () async {
    File(join(home.path, 'site-rules.json')).writeAsStringSync('{');
    await list().load();
    expect(state().damaged, isTrue);
    expect(state().rules.isEmpty, isTrue);

    File(
      join(home.path, 'site-rules.json'),
    ).writeAsStringSync('{"format": 1, "rules": [{"id": 1, "to": "block"}]}');
    await list().load();
    expect(state().damaged, isFalse);
    expect(state().lostBlock, isTrue);
  });

  test('what cannot be saved is used all the same and saved later', () async {
    final blocker = File(join(home.path, 'rules'))..writeAsStringSync('');
    store = SiteRuleStore(() async => blocker.path);
    container = openApp();
    list().add('a.example', SiteRoute.block);
    await store.load();
    expect(rules(), hasLength(1));
    expect(state().notSaved, isTrue);

    await list().retrySaving();
    expect(state().notSaved, isTrue);
    blocker.deleteSync();
    await list().retrySaving();
    expect(state().notSaved, isFalse);
    expect(await saved(), state().rules);
  });

  test('a plan tells what became of the rules and what it found', () async {
    list().add('a.example', SiteRoute.server, target: const SiteTarget('东京'));
    final change = list().add('b.example', SiteRoute.home);
    const found = SiteTarget('东京', profile: _profile, print: 'vless|a|1');
    const SiteRuleState active = (
      status: SiteRuleStatus.active,
      server: '东京',
      blocked: false,
      waiting: false,
    );
    container
        .read(siteRuleStatesProvider.notifier)
        .take(
          const SitePlan(
            states: {1: active},
            learned: {1: found, 2: found, 9: found},
          ),
        );
    expect(container.read(siteRuleStatesProvider), {1: active});
    expect(rules().map((rule) => rule.target), [found, null]);
    expect(await saved(), state().rules);
    list().undo(change);
    expect(rules().single.target, found);
  });

  test('the sites told of on Home go direct or nowhere for sure', () {
    container.listen(siteRuleCountsProvider, (_, _) {});
    expect(container.read(siteRuleCountsProvider), (direct: 0, blocked: 0));
    list().replace(
      const SiteRules(
        rules: [
          SiteRule(id: 1, site: 'a.test', to: SiteRoute.direct),
          SiteRule(id: 2, site: 'b.test', to: SiteRoute.direct),
          SiteRule(id: 3, site: 'c.test', to: SiteRoute.server, target: _tokyo),
          SiteRule(id: 4, site: 'd.test', to: SiteRoute.home),
        ],
      ),
    );
    container
        .read(siteRuleStatesProvider.notifier)
        .take(
          SitePlan(
            states: {
              for (final (id, status) in [
                (1, SiteRuleStatus.active),
                (2, SiteRuleStatus.needsConfirm),
                (3, SiteRuleStatus.serverGone),
                (4, SiteRuleStatus.active),
              ])
                id: (
                  status: status,
                  server: null,
                  blocked: status == SiteRuleStatus.serverGone,
                  waiting: false,
                ),
            },
          ),
        );
    expect(container.read(siteRuleCountsProvider), (direct: 1, blocked: 1));
  });

  test('a connection leads back to the rule a Core put it under', () {
    const rules = SiteRules(
      rules: [
        SiteRule(id: 1, site: 'example.com', to: SiteRoute.home),
        SiteRule(id: 2, site: 'example.com', exact: true, to: SiteRoute.direct),
        SiteRule(id: 3, site: '203.0.113.7', to: SiteRoute.block),
        SiteRule(id: 4, site: '203.0.113.0/24', to: SiteRoute.block),
        SiteRule(
          id: 5,
          site: 'old.test',
          to: SiteRoute.direct,
          confirmed: false,
        ),
      ],
    );
    for (final (rule, payload, id) in [
      ('DOMAIN-SUFFIX', 'example.com', 1),
      ('DomainSuffix', 'example.com', 1),
      ('DOMAIN', 'example.com', 2),
      ('DOMAIN', 'www.example.com', 2),
      ('DOMAIN', 'www.old.test', null),
      ('AND', '((DOMAIN,example.com),(OR,((PROCESS-NAME,chrome))))', 2),
      ('IP-CIDR', '203.0.113.7/32', 3),
      ('IPCIDR', '203.0.113.0/24', 4),
      ('DOMAIN-SUFFIX', 'old.test', null),
      ('DOMAIN-SUFFIX', 'other.test', null),
      ('DOMAIN-KEYWORD', 'example.com', null),
      ('SRC-IP-CIDR', '203.0.113.0/24', null),
      ('MATCH', '', null),
    ]) {
      expect(
        siteRuleBehind(
          _connection('x', rule: rule, payload: payload),
          rules,
        )?.id,
        id,
        reason: '$rule,$payload',
      );
    }
  });

  group('hits', () {
    SiteRuleHits hits({bool isDesktop = true}) {
      final hits = SiteRuleHits(isDesktop: isDesktop)
        ..follow(state().rules, _profile);
      addTearDown(hits.dispose);
      return hits;
    }

    test('go to the rule that takes the site', () {
      list()
        ..add('example.com', SiteRoute.home)
        ..add('a.example.com', SiteRoute.block)
        ..add('example.com', SiteRoute.block, exact: true)
        ..add('203.0.113.0/24', SiteRoute.block)
        ..add('203.0.113.7', SiteRoute.home);
      final counter = hits();
      for (final (host, ip, id) in [
        ('example.com', '', 3),
        ('www.Example.com', '', 3),
        ('docs.example.com', '', 1),
        ('b.a.example.com', '', 2),
        ('notexample.com', '', null),
        ('com', '', null),
        ('', '203.0.113.9', 4),
        ('', '203.0.113.7', 5),
        ('203.0.113.7', '', 5),
        ('', '198.51.100.1', null),
        ('', '', null),
        ('www.example.com', '203.0.113.9', 3),
      ]) {
        expect(
          counter.ruleFor(_connection(host, ip: ip))?.id,
          id,
          reason: '$host $ip',
        );
      }
    });

    test('count the connections and tell where the last one left from', () {
      list().add('example.com', SiteRoute.server, target: _tokyo);
      final counter = hits();
      var told = 0;
      counter.addListener(() => told++);
      expect(counter[1], isNull);
      counter
        ..add(_connection('example.com'))
        ..add(_connection('www.example.com', leftBy: '首尔'))
        ..add(_connection('example.org'));
      expect(counter[1], (count: 2, leftBy: '首尔'));
      expect(told, 2);
      counter.add(
        _connection(
          'example.com',
          failure: const ConnectionFailure(kind: ConnectionFailureKind.other),
        ),
      );
      expect(counter[1], (count: 3, leftBy: null));
    });

    test('start over for a rule that changed and only for that', () {
      list()
        ..add('a.example', SiteRoute.server, target: const SiteTarget('东京'))
        ..add('b.example', SiteRoute.home);
      final counter = hits()
        ..add(_connection('a.example'))
        ..add(_connection('b.example'));
      list()
        ..learn({1: _tokyo})
        ..choose(2, SiteRoute.block);
      counter.follow(state().rules, _profile);
      expect(counter[1]?.count, 1);
      expect(counter[2], isNull);
    });

    test('of a direct rule are those of a browser that it takes', () {
      list().add('example.com', SiteRoute.direct);
      final desktop = hits();
      for (final other in [
        _connection('example.com', process: 'ssh'),
        _connection('example.com', port: '8443'),
        _connection('example.com', network: 'udp'),
      ]) {
        desktop.add(other);
      }
      expect(desktop[1], isNull);
      for (final process in ['firefox.exe', 'com.apple.WebKit.Networking']) {
        desktop.add(_connection('example.com', process: process));
      }
      expect(desktop[1]?.count, 2);

      final phone = hits(isDesktop: false)
        ..add(_connection('example.com', process: ''));
      expect(phone[1]?.count, 1);
    });

    test('leave out what does not count here', () {
      list().replace(
        const SiteRules(
          rules: [
            SiteRule(
              id: 1,
              site: 'a.example',
              to: SiteRoute.direct,
              confirmed: false,
            ),
            SiteRule(
              id: 2,
              site: 'b.example',
              to: SiteRoute.block,
              scope: SiteScope.only({91}),
            ),
            SiteRule(id: 3, site: 'c.example', to: SiteRoute.home),
            SiteRule(id: 4, site: 'c.example', to: SiteRoute.block, from: 7),
          ],
        ),
      );
      final counter = hits();
      for (final host in ['a.example', 'b.example', 'c.example']) {
        counter.add(_connection(host));
      }
      expect(
        [for (var id = 1; id <= 4; id++) counter[id]?.count],
        [null, null, 1, null],
      );
    });

    test('follow the rules and the profile in use', () {
      final counter = container.read(siteRuleHitsProvider)
        ..add(_connection('example.com'));
      list().add('example.com', SiteRoute.home);
      counter.add(_connection('example.com'));
      expect(counter[1]?.count, 1);
      container.read(currentProfileIdProvider.notifier).value = null;
      counter.add(_connection('example.com'));
      expect(counter[1]?.count, 1);
    });
  });
}

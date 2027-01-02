import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/retired_settings.dart';
import 'package:fl_clash/common/site_rule_store.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/site_rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/fake_concord.dart';
import '../helpers/older_rules.dart';
import '../helpers/preferences.dart';
import '../helpers/site_rules.dart';

const _subscription = Profile(id: 1, autoUpdateDuration: Duration.zero);
final _scripted = _subscription.copyWith(id: 2, scriptId: 9);
final _manual = _subscription.copyWith(id: 3, type: ProfileType.custom);

const _blocked = Rule(
  id: 11,
  ruleAction: RuleAction.DOMAIN_SUFFIX,
  content: 'ads.example',
  ruleTarget: 'REJECT',
  order: 'a',
);
const _direct = Rule(
  id: 12,
  ruleAction: RuleAction.DOMAIN_SUFFIX,
  content: 'bank.example',
  ruleTarget: 'DIRECT',
  order: 'b',
);
const _program = Rule(
  id: 13,
  ruleAction: RuleAction.PROCESS_NAME,
  content: 'game.exe',
  ruleTarget: 'Games',
  customExit: true,
  order: 'c',
);

class _NoRules extends MemorySiteRules {
  _NoRules() : super(const SiteRules(seen: {99: 'x'}));

  @override
  Future<KeptSiteRules> load() => throw StateError('gone');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database testDatabase;
  late SiteRuleStore store;
  late Directory home;
  late CoreController desktop;

  setUp(() async {
    await mockPreferences();
    testDatabase = Database(NativeDatabase.memory());
    database = testDatabase;
    addTearDown(testDatabase.close);
    home = Directory.systemTemp.createTempSync('myntra-upgrade-');
    store = SiteRuleStore(() async => home.path);
    addTearDown(() => home.deleteSync(recursive: true));
    desktop = CoreController.scoped((await FakeConcord.open()).service);
  });

  Future<ProviderContainer> launch({
    bool isPhone = false,
    SiteRuleStore? keeper,
  }) async {
    final container = ProviderContainer(
      overrides: [
        siteRuleKeeperProvider.overrideWithValue(keeper ?? store),
        if (!isPhone) coreHandlerProvider.overrideWithValue(desktop),
      ],
    );
    addTearDown(container.dispose);
    container
        .read(profilesProvider.notifier)
        .reorder(await testDatabase.profilesDao.query().get());
    await container.read(upgradeActionProvider.notifier).start();
    return container;
  }

  Future<void> have({
    List<Profile> profiles = const [_subscription],
    List<(Rule, int?)> rules = const [],
  }) async {
    await testDatabase.profilesDao.putAll([
      for (final profile in profiles) profile.toCompanion(),
    ]);
    for (final (rule, profileId) in rules) {
      await testDatabase.rulesDao.putRule(rule, profileId: profileId);
    }
  }

  SiteRules rulesOf(ProviderContainer container) =>
      container.read(siteRuleListProvider).rules;

  Set<RetiredFeature> toldBy(ProviderContainer container) =>
      container.read(upgradeActionProvider);

  Future<void> readAll(ProviderContainer container) =>
      container.read(upgradeActionProvider.notifier).confirm(toldBy(container));

  test('who never had such rules gets no file and nothing to read', () async {
    for (final profiles in [
      <Profile>[],
      [_subscription],
    ]) {
      await have(profiles: profiles);
      final container = await launch();
      expect(rulesOf(container), const SiteRules());
      expect(toldBy(container), isEmpty);
      expect(home.listSync(), isEmpty);
    }
  });

  for (final isPhone in [false, true]) {
    test(
      'the rules of an older version are there before the '
      '${isPhone ? 'phone' : 'computer'} connects, and told of once',
      () async {
        await have(
          rules: [(_blocked, null), (_direct, null), (_program, null)],
        );

        final container = await launch(isPhone: isPhone);

        final rules = rulesOf(container);
        expect(
          [
            for (final rule in rules.rules)
              (rule.site, rule.to, rule.confirmed),
          ],
          [
            ('ads.example', SiteRoute.block, true),
            ('bank.example', SiteRoute.direct, false),
          ],
        );
        expect(rules.frozen.single.head, 'PROCESS-NAME,game.exe');
        expect((await store.load()).rules, rules);
        const told = {RetiredFeature.rulesMoved, RetiredFeature.rulesConfirm};
        expect(toldBy(container), told);

        expect(toldBy(await launch(isPhone: isPhone)), told);
        await readAll(container);
        expect(toldBy(container), isEmpty);
        for (var start = 0; start < 2; start++) {
          final later = await launch(isPhone: isPhone);
          expect(rulesOf(later), rules);
          expect(toldBy(later), isEmpty);
        }
      },
    );
  }

  test('a rule nobody can read is listed and takes no other along', () async {
    await have(rules: [(_blocked, null)]);
    await testDatabase.customStatement(
      'INSERT INTO rules (id, rule_action, content, rule_target) '
      "VALUES (20, 'FUTURE', 'x', 'REJECT')",
    );

    final container = await launch();

    expect(rulesOf(container).rules.single.site, 'ads.example');
    expect(rulesOf(container).dropped.single.line, 'FUTURE,x,REJECT');
    expect(toldBy(container), {
      RetiredFeature.rulesMoved,
      RetiredFeature.rulesDropped,
    });
  });

  test('a script, a profile filled in by hand and unused servers are told of '
      'once', () async {
    await have(profiles: [_scripted, _manual]);
    await testDatabase.customProxies.put(
      const CustomProxy(
        id: 4,
        definition: {'name': 'Own', 'type': 'ss', 'server': 'a.example'},
      ).toCompanion(),
    );

    final container = await launch();

    expect(rulesOf(container).scripts, const [HeldScript(2)]);
    expect(toldBy(container), {
      RetiredFeature.script,
      RetiredFeature.custom,
      RetiredFeature.servers,
    });
    await readAll(container);
    expect(toldBy(await launch()), isEmpty);
    expect(toldBy(await launch()), isEmpty);
  });

  test('a script somebody released stays so', () async {
    await have(profiles: [_scripted]);
    final container = await launch();
    container.read(siteRuleListProvider.notifier).release(2);
    await store.load();

    expect(rulesOf(await launch()).scripts, const [
      HeldScript(2, released: true),
    ]);
  });

  test('a profile with a script stays held when the older rules cannot be '
      'read, and the rules here stay', () async {
    await have(profiles: [_scripted], rules: [(_blocked, null)]);
    await launch();
    final before = (await store.load()).rules;
    await store.save(before.copyWith(scripts: const []));
    await testDatabase.customStatement('DROP TABLE rules');

    final container = await launch();

    expect(rulesOf(container), before);
  });

  test('a store that fails outright leaves the older rules in place', () async {
    await have(rules: [(_blocked, null)]);
    final container = await launch(keeper: _NoRules());
    expect(rulesOf(container).rules.single.site, 'ads.example');
  });

  test('rules that could not be written are taken in again, and told of '
      'again', () async {
    await have(rules: [(_blocked, null)]);
    final full = await launch(keeper: FullDiskSiteRules());
    final rules = rulesOf(full);
    expect(rules.rules, hasLength(1));
    expect(full.read(siteRuleListProvider).notSaved, isTrue);

    final container = await launch();

    expect(rulesOf(container), rules);
    expect(toldBy(container), {RetiredFeature.rulesMoved});
  });

  test('broken files give the older rules back', () async {
    await have(rules: [(_blocked, null)]);
    final rules = rulesOf(await launch());
    for (final file in home.listSync().whereType<File>()) {
      file.writeAsStringSync('{');
    }

    final container = await launch();

    expect(rulesOf(container), rules);
    expect(container.read(siteRuleListProvider).damaged, isTrue);
    expect((await store.load()).rules, rules);
  });

  test('what somebody changed or deleted here stays, and what an older '
      'version changed since counts again', () async {
    await have(
      rules: [
        (_blocked, null),
        (_direct, null),
        (_program, null),
        (_blocked.copyWith(id: 14, content: 'gone.example'), null),
      ],
    );
    final container = await launch();
    final list = container.read(siteRuleListProvider.notifier);
    int idOf(String site) =>
        rulesOf(container).rules.singleWhere((rule) => rule.site == site).id;
    list.confirm(idOf('bank.example'));
    list.remove({idOf('gone.example')});
    await readAll(container);
    final changed = (await store.load()).rules;
    expect(changed, rulesOf(container));

    final later = await launch();
    expect(rulesOf(later), changed);
    expect(toldBy(later), isEmpty);

    await testDatabase.rulesDao.putRule(
      _blocked.copyWith(ruleTarget: 'Tokyo', customExit: true),
    );
    await testDatabase.rulesDao.putDisabled(1, 13);
    final again = await launch();
    final rules = rulesOf(again);
    expect(
      {for (final rule in rules.rules) rule.site: (rule.to, rule.confirmed)},
      {
        'ads.example': (SiteRoute.server, true),
        'bank.example': (SiteRoute.direct, true),
      },
    );
    expect(rules.frozen.single.scope, const SiteScope.except({1}));
    expect(toldBy(again), {RetiredFeature.rulesMoved});

    await readAll(again);
    await testDatabase.customStatement(
      '''UPDATE profiles SET exit_targets = '{"Tokyo":"REJECT"}' WHERE id = 1''',
    );
    final exits = rulesOf(await launch()).rules;
    expect(
      {for (final rule in exits) (rule.site, rule.to)},
      {
        ('ads.example', SiteRoute.server),
        ('ads.example', SiteRoute.block),
        ('bank.example', SiteRoute.direct),
      },
    );
  });
}

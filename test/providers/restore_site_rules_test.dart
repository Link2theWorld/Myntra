import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:drift/native.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/retired_settings.dart';
import 'package:fl_clash/common/site_rule_store.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/site_rules.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/preferences.dart';
import '../helpers/site_rules.dart';

class _SetupAction extends SetupAction {
  static var applied = 0;

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) =>
      applied++;
}

const _profile = Profile(id: 1, autoUpdateDuration: Duration.zero);

Rule _old(int id, String site, String to, {String order = 'a'}) => Rule(
  id: id,
  ruleAction: RuleAction.DOMAIN_SUFFIX,
  content: site,
  ruleTarget: to,
  order: order,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database testDatabase;
  late Directory home;
  late MemorySiteRules kept;

  setUp(() async {
    loadAppLocalizations(const Locale('en'));
    await mockPreferences({'version': 1});
    home = Directory.systemTemp.createTempSync('myntra-restore-rules-');
    await useAppPaths(home);
    addTearDown(() => home.deleteSync(recursive: true));
    testDatabase = Database(NativeDatabase.memory());
    database = testDatabase;
    addTearDown(testDatabase.close);
    kept = MemorySiteRules();
    _SetupAction.applied = 0;
  });

  ProviderContainer open({bool isOverride = false}) {
    final container = ProviderContainer(
      overrides: [
        siteRuleKeeperProvider.overrideWithValue(kept),
        setupActionProvider.overrideWith(_SetupAction.new),
      ],
    )..listen(configProvider, (_, _) {});
    addTearDown(container.dispose);
    container
        .read(appSettingProvider.notifier)
        .update(
          (state) => state.copyWith(
            restoreStrategy: isOverride
                ? RestoreStrategy.override
                : RestoreStrategy.compatible,
          ),
        );
    return container;
  }

  Future<void> start(ProviderContainer container) =>
      container.read(upgradeActionProvider.notifier).start();

  SiteRules rulesOf(ProviderContainer container) =>
      container.read(siteRuleListProvider).rules;

  Map<String, SiteRoute> goneBy(ProviderContainer container) => {
    for (final rule in rulesOf(container).rules)
      if (rule.confirmed) rule.site: rule.to,
  };

  Set<RetiredFeature> toldBy(ProviderContainer container) =>
      container.read(upgradeActionProvider);

  BackupAction actionOf(ProviderContainer container) =>
      container.read(backupActionProvider.notifier);

  Future<String> backUp(ProviderContainer container) async {
    final path = join(home.path, 'kept.zip');
    await actionOf(container).backup((archivePath) async {
      File(archivePath).copySync(path);
      return true;
    });
    return path;
  }

  /// The archive with [name] holding [content], or without it for null.
  String rewritten(String archivePath, String name, String? content) {
    final archive = ZipDecoder().decodeBytes(
      File(archivePath).readAsBytesSync(),
    );
    final changed = Archive();
    for (final file in archive.files) {
      if (file.name != name) changed.addFile(file);
    }
    if (content != null) changed.addFile(ArchiveFile.string(name, content));
    final path = join(home.path, 'rewritten-$uniqueId.zip');
    File(path).writeAsBytesSync(ZipEncoder().encode(changed));
    return path;
  }

  /// What is on the device: a rule of an older version that was confirmed, one
  /// that was deleted, and one made here.
  Future<ProviderContainer> device({
    required bool isOverride,
    List<Rule> rules = const [],
  }) async {
    await testDatabase.profilesDao.putAll([_profile.toCompanion()]);
    for (final rule in rules) {
      await testDatabase.rulesDao.putRule(rule);
    }
    final container = open(isOverride: isOverride);
    await start(container);
    return container;
  }

  for (final option in [RestoreOption.all, RestoreOption.onlyProfiles]) {
    group('restoring ${option.name}', () {
      MigrationData backupOf(List<Rule> rules) => MigrationData(
        hasDatabaseSnapshot: true,
        profiles: const [_profile],
        rules: rules,
      );

      test('over everything brings the rules back as they were', () async {
        final source = await device(
          isOverride: true,
          rules: [
            _old(11, 'old.example', 'REJECT'),
            _old(12, 'bank.example', 'DIRECT', order: 'b'),
            _old(13, 'gone.example', 'REJECT', order: 'c'),
          ],
        );
        final list = source.read(siteRuleListProvider.notifier)
          ..add('new.example', SiteRoute.block);
        int idOf(String site) =>
            rulesOf(source).rules.singleWhere((rule) => rule.site == site).id;
        list
          ..confirm(idOf('bank.example'))
          ..remove({idOf('gone.example')});
        final backedUp = rulesOf(source);
        final archivePath = await backUp(source);

        list
          ..remove({for (final rule in backedUp.rules) rule.id})
          ..add('here.example', SiteRoute.direct);
        await testDatabase.rulesDao.delRules([11, 12, 13]);
        await actionOf(source).restore(option, (_) async => archivePath);

        expect(rulesOf(source), backedUp);
        expect(kept.rules, backedUp);
        expect(goneBy(source), {
          'old.example': SiteRoute.block,
          'bank.example': SiteRoute.direct,
          'new.example': SiteRoute.block,
        });
        expect(_SetupAction.applied, 1);
      });

      test('over everything by an older version leaves nothing that was '
          'made here', () async {
        final rules = [
          _old(11, 'a.example', 'REJECT'),
          _old(12, 'bank.example', 'DIRECT', order: 'b'),
        ];
        final container = await device(isOverride: true, rules: rules);
        final list = container.read(siteRuleListProvider.notifier);
        for (final rule in rulesOf(container).rules) {
          list.confirm(rule.id);
        }
        list
          ..remove({
            rulesOf(
              container,
            ).rules.singleWhere((rule) => rule.site == 'a.example').id,
          })
          ..add('here.example', SiteRoute.direct);
        expect(goneBy(container).values.toSet(), {SiteRoute.direct});

        await actionOf(container).applyRestore(backupOf(rules), option);

        expect(goneBy(container), {'a.example': SiteRoute.block});
        expect(
          [
            for (final rule in rulesOf(container).rules)
              if (!rule.confirmed) (rule.site, rule.to),
          ],
          [('bank.example', SiteRoute.direct)],
        );
        expect(kept.rules, rulesOf(container));
        expect(toldBy(container), {
          RetiredFeature.rulesMoved,
          RetiredFeature.rulesConfirm,
        });
      });

      test('into what is here adds what is missing', () async {
        final container = await device(
          isOverride: false,
          rules: [_old(11, 'old.example', 'REJECT')],
        );
        final list = container.read(siteRuleListProvider.notifier)
          ..add('there.example', SiteRoute.block)
          ..add('both.example', SiteRoute.direct);
        final archivePath = await backUp(container);
        list
          ..remove({for (final rule in rulesOf(container).rules) rule.id})
          ..add('both.example', SiteRoute.block)
          ..add('here.example', SiteRoute.home);

        await actionOf(container).restore(option, (_) async => archivePath);

        expect(goneBy(container), {
          'old.example': SiteRoute.block,
          'there.example': SiteRoute.block,
          'both.example': SiteRoute.block,
          'here.example': SiteRoute.home,
        });
        expect(kept.rules, rulesOf(container));
      });

      test('by an older version into what is here brings its rules over '
          'again', () async {
        final container = await device(
          isOverride: false,
          rules: [
            _old(11, 'a.example', 'REJECT'),
            _old(12, 'stays.example', 'REJECT', order: 'b'),
          ],
        );
        final list = container.read(siteRuleListProvider.notifier)
          ..remove({for (final rule in rulesOf(container).rules) rule.id})
          ..add('here.example', SiteRoute.direct);
        await pumpEventQueue();
        expect(list.state.rules.rules, hasLength(1));

        await actionOf(container).applyRestore(
          backupOf([
            _old(11, 'a.example', 'REJECT'),
            _old(21, 'b.example', 'REJECT', order: 'c'),
          ]),
          option,
        );

        expect(goneBy(container), {
          'here.example': SiteRoute.direct,
          'a.example': SiteRoute.block,
          'b.example': SiteRoute.block,
        });
      });

      for (final isOverride in [true, false]) {
        test('that fails ${isOverride ? 'over' : 'into'} what is here leaves '
            'the rules alone', () async {
          final container = await device(
            isOverride: isOverride,
            rules: [_old(11, 'a.example', 'REJECT')],
          );
          container
              .read(siteRuleListProvider.notifier)
              .add('here.example', SiteRoute.direct);
          final before = rulesOf(container);
          await testDatabase.customStatement(
            'CREATE TRIGGER refuse BEFORE INSERT ON rules '
            "BEGIN SELECT RAISE(ABORT, 'refused'); END",
          );

          await expectLater(
            actionOf(
              container,
            ).applyRestore(backupOf([_old(21, 'b.example', 'REJECT')]), option),
            throwsA(anything),
          );

          expect(rulesOf(container), before);
          expect(kept.rules, before);
          expect(_SetupAction.applied, 0);
        });

        test('takes an unreadable rule as text when it goes '
            '${isOverride ? 'over' : 'into'} what is here', () async {
          final source = await device(
            isOverride: isOverride,
            rules: [_old(11, 'a.example', 'REJECT')],
          );
          await testDatabase.customStatement(
            'INSERT INTO rules (id, rule_action, content, rule_target) '
            "VALUES (20, 'FUTURE', 'x', 'REJECT')",
          );
          final archivePath = rewritten(
            await backUp(source),
            siteRulesFileName,
            null,
          );
          await testDatabase.rulesDao.delRules([11, 20]);
          kept.rules = const SiteRules();
          final container = open(isOverride: isOverride);
          await start(container);
          expect(rulesOf(container).rules, isEmpty);

          await actionOf(container).restore(option, (_) async => archivePath);

          expect(goneBy(container), {'a.example': SiteRoute.block});
          expect(rulesOf(container).dropped.map((rule) => rule.line), [
            'FUTURE,x,REJECT',
          ]);
          expect(toldBy(container), {
            RetiredFeature.rulesMoved,
            RetiredFeature.rulesDropped,
          });
        });
      }
    });
  }

  for (final isOverride in [true, false]) {
    test('settings alone leave the rules alone '
        '${isOverride ? 'even when they go over everything' : ''}', () async {
      final container = await device(
        isOverride: isOverride,
        rules: [_old(11, 'a.example', 'REJECT')],
      );
      final before = rulesOf(container);

      await actionOf(container).applyRestore(
        MigrationData(
          configMap: jsonDecode(
            jsonEncode(container.read(configProvider).toJson()),
          ),
        ),
        RestoreOption.all,
      );

      expect(rulesOf(container), before);
      expect(_SetupAction.applied, 0);
    });
  }

  test('the oldest backups have their rules brought over as well', () async {
    for (final isOverride in [false, true]) {
      final container = await device(isOverride: isOverride);
      await actionOf(container).applyRestore(
        MigrationData(
          profiles: const [_profile],
          rules: [_old(11, 'a.example', 'REJECT')],
        ),
        RestoreOption.onlyProfiles,
      );
      expect(goneBy(container), {'a.example': SiteRoute.block});
      kept.rules = const SiteRules();
      await testDatabase.rulesDao.delRules([11]);
    }
  });

  test('what an older version had in its settings is told of again, and its '
      'password goes nowhere', () async {
    final container = await device(isOverride: false);
    await preferences.addRetiredFeatures({RetiredFeature.webdav});
    await container.read(upgradeActionProvider.notifier).confirm({
      RetiredFeature.webdav,
    });
    final settings =
        jsonDecode(
              File(
                'test/fixtures/settings/concord-5.2.0.json',
              ).readAsStringSync(),
            )
            as Map<String, Object?>;
    Future<void> restore(RestoreOption option) =>
        actionOf(container).applyRestore(
          MigrationData(
            configMap: {
              ...settings,
              'davProps': {
                'uri': 'https://dav.example',
                'user': 'a',
                'password': 'secret',
              },
            },
            profiles: [_profile.copyWith(id: 2, scriptId: 5)],
          ),
          option,
        );

    await restore(RestoreOption.onlyProfiles);
    expect(toldBy(container), {RetiredFeature.script});
    await restore(RestoreOption.all);
    expect(toldBy(container), {RetiredFeature.script, RetiredFeature.webdav});
    expect(rulesOf(container).scripts, const [HeldScript(2)]);
    expect(
      jsonEncode(container.read(configProvider)),
      isNot(contains('secret')),
    );
  });

  test('a broken rule file stops a restore over everything, and is told of '
      'in any other', () async {
    final source = await device(
      isOverride: true,
      rules: [_old(11, 'a.example', 'REJECT')],
    );
    final archivePath = rewritten(await backUp(source), siteRulesFileName, '{');
    final before = rulesOf(source);
    await expectLater(
      actionOf(source).restore(RestoreOption.all, (_) async => archivePath),
      throwsA(isA<MessageException>()),
    );
    expect(rulesOf(source), before);

    final container = open();
    await start(container);
    container.read(siteRuleListProvider.notifier).remove({
      for (final rule in rulesOf(container).rules) rule.id,
    });
    await actionOf(
      container,
    ).restore(RestoreOption.all, (_) async => archivePath);
    expect(goneBy(container), {'a.example': SiteRoute.block});
    expect(container.read(siteRuleListProvider).lostBlock, isTrue);
  });

  test('a backup of its own always holds the rules, even none', () async {
    final container = await device(isOverride: false);
    final archive = ZipDecoder().decodeBytes(
      File(await backUp(container)).readAsBytesSync(),
    );
    final file = archive.findFile(siteRulesFileName)!;
    expect(
      SiteRules.read(utf8.decode(file.content as List<int>))?.rules,
      const SiteRules(),
    );
  });
}

import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

class _RecordingSetupAction extends SetupAction {
  final forced = <bool>[];

  int get applies => forced.length;

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    forced.add(force);
  }
}

/// Only a change the current custom profile can see is worth a reapply.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const profileId = 1;
  const standardProfileId = 2;
  const otherCustomId = 4;
  const rules = ClashProvider(
    id: 11,
    label: 'Ad block',
    behavior: RuleProviderBehavior.domain,
    format: RuleProviderFormat.text,
  );

  late Directory home;
  late db.Database testDatabase;
  late ProviderContainer container;
  late _RecordingSetupAction setup;
  late RuleSetInfo compiled;
  late Exception? compileError;
  late Completer<void>? compileGate;
  late List<({String name, String url})> compiles;
  late List<String> reloads;
  late Exception? reloadError;

  setUpAll(() async {
    home = Directory.systemTemp.createTempSync('flclash-providers-action-');
    await useAppPaths(home);
  });

  tearDownAll(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  setUp(() async {
    testDatabase = db.Database(NativeDatabase.memory());
    db.database = testDatabase;
    setup = _RecordingSetupAction();
    const profile = Profile(
      id: profileId,
      label: 'Custom',
      type: ProfileType.custom,
      autoUpdateDuration: Duration.zero,
    );
    const standardProfile = Profile(
      id: standardProfileId,
      label: 'Standard',
      autoUpdateDuration: Duration.zero,
    );
    const otherCustom = Profile(
      id: otherCustomId,
      label: 'Other custom',
      type: ProfileType.custom,
      autoUpdateDuration: Duration.zero,
    );
    for (final item in [profile, standardProfile, otherCustom]) {
      await testDatabase.profiles.put(item.toCompanion());
    }
    compiled = (
      behavior: RuleProviderBehavior.domain,
      format: RuleProviderFormat.text,
    );
    compileError = null;
    compileGate = null;
    compiles = [];
    reloads = [];
    reloadError = null;
    final cacheRoot = Directory(await appPath.providerCacheRootPath);
    if (cacheRoot.existsSync()) cacheRoot.deleteSync(recursive: true);
    final core = _MockCoreHandlerInterface();
    when(() => core.updateExternalProvider(any())).thenAnswer((
      invocation,
    ) async {
      reloads.add(invocation.positionalArguments.single as String);
      if (reloadError case final error?) throw error;
    });
    when(() => core.compileRuleSet(any(), url: any(named: 'url'))).thenAnswer((
      invocation,
    ) async {
      final name = invocation.positionalArguments.single as String;
      final url = invocation.namedArguments[#url] as String;
      await compileGate?.future;
      compiles.add((name: name, url: url));
      if (compileError case final error?) throw error;
      final source = File(await appPath.getProviderCachePath(name));
      if (url.isNotEmpty) {
        source
          ..createSync(recursive: true)
          ..writeAsStringSync('downloaded');
      }
      if (compiled.behavior != RuleProviderBehavior.classical &&
          compiled.format != RuleProviderFormat.mrs) {
        File(
          '${source.path}.mrs',
        ).writeAsStringSync('mrs of ${source.readAsStringSync()}');
      }
      return compiled;
    });
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(
          () => TestProfiles([profile, standardProfile, otherCustom]),
        ),
        setupActionProvider.overrideWith(() => setup),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    container.listen(currentProfileProvider, (_, _) {});
    container.read(currentProfileIdProvider.notifier).value = profileId;
    await pumpEventQueue();
  });

  tearDown(() async {
    container.dispose();
    await testDatabase.close();
  });

  ClashProvidersAction action() =>
      container.read(clashProvidersActionProvider.notifier);

  Future<void> useIn(int owner, String name, {required int id}) async {
    await testDatabase.proxyGroups.put(
      ProxyGroup(
        id: id,
        name: 'Auto',
        type: GroupType.URLTest,
        use: [name],
        order: 'a',
      ).toCompanion(owner),
    );
  }

  Future<void> ruleSetIn(int owner, String name, {required int id}) async {
    await testDatabase.rulesDao.putRule(
      Rule(
        id: id,
        ruleAction: RuleAction.RULE_SET,
        ruleProvider: name,
        ruleTarget: 'DIRECT',
        order: 'a',
      ),
      profileId: owner,
    );
  }

  Future<ClashProvider> stored(int id) async =>
      (await testDatabase.clashProvidersDao.query().get()).singleWhere(
        (provider) => provider.id == id,
      );

  Future<String?> read(Future<String> path) async {
    final file = File(await path);
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  Future<List<int>> users(String label) async => [
    for (final profile in await action().profilesReferencing(
      ProviderKind.rule,
      label,
    ))
      profile.id,
  ];

  test('a rule set is used by the custom profiles whose rules or DNS name '
      'it', () async {
    await ruleSetIn(profileId, 'Ad block', id: 30);
    await ruleSetIn(standardProfileId, 'Ad block', id: 31);
    expect(await users('Ad block'), [profileId]);

    container
        .read(profilesProvider.notifier)
        .updateProfile(
          otherCustomId,
          (profile) => profile.copyWith(
            overrides: const ProfileOverrides(
              dns: Dns(nameserverPolicy: {'rule-set:Ad block': '223.5.5.5'}),
              dnsOverrideKeys: {DnsOverrideKey.nameserverPolicy},
            ),
          ),
        );
    expect(await users('Ad block'), [profileId, otherCustomId]);
  });

  group('a rule set downloaded again', () {
    const remote = ClashProvider(
      id: 41,
      label: 'Remote',
      url: 'https://example.com/r.list',
      behavior: RuleProviderBehavior.domain,
      format: RuleProviderFormat.text,
    );

    setUp(() async {
      await ruleSetIn(profileId, 'Remote', id: 30);
      await testDatabase.clashProvidersDao.putAll([remote.toCompanion()]);
    });

    test('is read again in place while its definition holds', () async {
      await action().refresh(remote);

      expect(compiles.single, (name: remote.fileName, url: remote.url));
      expect(await read(remote.corePath), 'mrs of downloaded');
      expect(reloads, ['Remote']);
      expect(setup.applies, 0);
    });

    test('reapplies and drops its mrs once it turns classical', () async {
      File(await remote.compiledPath)
        ..createSync(recursive: true)
        ..writeAsStringSync('old mrs');
      compiled = (
        behavior: RuleProviderBehavior.classical,
        format: RuleProviderFormat.text,
      );

      await action().refresh(remote);

      expect(
        (await stored(remote.id)).behavior,
        RuleProviderBehavior.classical,
      );
      expect(File(await remote.compiledPath).existsSync(), isFalse);
      expect(reloads, isEmpty);
      expect(setup.forced, [true]);
    });

    test('reapplies when the Core does not run it', () async {
      reloadError = const CoreMethodException(
        code: 'provider_not_found',
        message: 'Remote',
      );

      await action().refresh(remote);

      expect(reloads, ['Remote']);
      expect(setup.forced, [true]);
    });

    test('leaves a run that does not use it alone', () async {
      for (final id in [otherCustomId, standardProfileId]) {
        container.read(currentProfileIdProvider.notifier).value = id;
        await action().refresh(remote);
      }

      expect(compiles, hasLength(2));
      expect(reloads, isEmpty);
      expect(setup.applies, 0);
    });

    test('keeps what it was when the Core refuses the download', () async {
      compileError = const CoreMethodException(
        code: 'rule_set_mixed',
        message: 'mixed',
      );

      await expectLater(
        action().refresh(remote),
        throwsA(isA<CoreMethodException>()),
      );

      expect(await stored(remote.id), remote);
      expect(reloads, isEmpty);
      expect(setup.applies, 0);
    });

    group('while a backup is restored', () {
      late Future<void> updating;

      setUp(() async {
        compileGate = Completer();
        updating = action().refresh(remote);
        await pumpEventQueue();
      });

      Future<void> restore(List<ClashProvider> providers) async {
        await testDatabase.delete(testDatabase.clashProviders).go();
        await testDatabase.clashProvidersDao.putAll([
          for (final provider in providers) provider.toCompanion(),
        ]);
        compileGate!.complete();
        await updating;
      }

      test('leaves no file of a set that is gone', () async {
        final moved = remote.copyWith(url: 'https://example.com/moved.list');

        await restore([moved]);

        expect(await stored(remote.id), moved);
        expect(File(await remote.path).existsSync(), isFalse);
        expect(File(await remote.compiledPath).existsSync(), isFalse);
        expect(reloads, isEmpty);
        expect(setup.applies, 0);
      });

      test('keeps the name it then has', () async {
        await restore([
          remote.copyWith(
            label: 'Renamed',
            behavior: RuleProviderBehavior.classical,
          ),
        ]);

        final next = await stored(remote.id);
        expect(next.label, 'Renamed');
        expect(next.behavior, RuleProviderBehavior.domain);
      });
    });
  });

  test('prepare builds a missing mrs and keeps what the Core found', () async {
    await testDatabase.clashProvidersDao.putAll([rules.toCompanion()]);
    File(await rules.path)
      ..createSync(recursive: true)
      ..writeAsStringSync('10.0.0.0/8');
    compiled = (
      behavior: RuleProviderBehavior.ipcidr,
      format: RuleProviderFormat.text,
    );

    final prepared = await action().prepare(rules);

    expect(compiles.single, (name: rules.fileName, url: ''));
    expect(prepared.behavior, RuleProviderBehavior.ipcidr);
    expect((await stored(rules.id)).behavior, RuleProviderBehavior.ipcidr);
    expect(await read(prepared.compiledPath), 'mrs of 10.0.0.0/8');

    expect(await action().prepare(prepared), prepared);
    expect(compiles, hasLength(1));
  });

  test('prepare downloads a remote set whose cache is gone', () async {
    const remote = ClashProvider(
      id: 42,
      label: 'Remote',
      url: 'https://example.com/r.list',
      behavior: RuleProviderBehavior.domain,
      format: RuleProviderFormat.text,
    );

    final prepared = await action().prepare(remote);

    expect(compiles.single, (name: remote.fileName, url: remote.url));
    expect(prepared, remote);
    expect(await read(remote.corePath), 'mrs of downloaded');
  });

  test('prepare leaves a set the Core cannot build to the Core', () async {
    compileError = const CoreMethodException(code: 'core_error', message: '');

    expect(await action().prepare(rules), rules);
  });

  group('a profile as a provider', () {
    const home = Profile(
      id: 3,
      label: 'Home',
      autoUpdateDuration: Duration.zero,
    );

    setUp(() async {
      container.read(profilesProvider.notifier).put(home);
      await useIn(profileId, 'Home', id: 20);
      await useIn(otherCustomId, 'Home', id: 21);
    });

    ProfilesAction profiles() =>
        container.read(profilesActionProvider.notifier);

    test('is used by the custom profiles its label reaches', () async {
      expect(
        (await profiles().providerUsers(home)).map((profile) => profile.id),
        [profileId, otherCustomId],
      );
    });

    test('a custom profile is never one, even under a label in use', () async {
      final custom = container
          .read(profilesProvider)
          .singleWhere((profile) => profile.id == profileId);
      await useIn(otherCustomId, custom.realLabel, id: 22);

      expect(await profiles().providerUsers(custom), isEmpty);
    });

    test('forces a reapply of the profile whose groups use it', () async {
      await action().applyIfReferenced(ProviderKind.proxy, {
        'Home',
      }, force: true);
      await action().applyIfReferenced(ProviderKind.proxy, {
        'Elsewhere',
      }, force: true);

      expect(setup.forced, [true]);
    });

    test(
      'a group taking in every provider or proxy reapplies only on the named',
      () async {
        await testDatabase.proxyGroups.put(
          const ProxyGroup(
            id: 23,
            name: 'All',
            type: GroupType.Selector,
            includeAllProxies: true,
            includeAllProviders: true,
            order: 'b',
          ).toCompanion(profileId),
        );

        await action().applyIfReferenced(ProviderKind.proxy, {
          'Elsewhere',
        }, force: true);
        await action().applyIfReferenced(ProviderKind.proxy, {
          'Home',
        }, force: true);

        expect(setup.forced, [true]);
      },
    );
  });
}

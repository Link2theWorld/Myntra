import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/fake_concord.dart';
import '../helpers/test_profiles.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

class _ClashProvidersAction extends ClashProvidersAction {
  final asked = <String>[];
  Completer<void>? gate;
  Exception? error;

  @override
  Future<void> refresh(ClashProvider provider) async {
    asked.add(provider.label);
    await gate?.future;
    if (error case final error?) throw error;
  }
}

const _manual = Profile(
  id: 1,
  label: 'Manual',
  type: ProfileType.custom,
  autoUpdateDuration: Duration.zero,
);

const _subscription = Profile(
  id: 2,
  label: 'Subscription',
  url: 'https://example.com/sub',
  type: ProfileType.url,
  autoUpdateDuration: Duration.zero,
);

const _ads = ClashProvider(
  id: 11,
  label: 'Ads',
  url: 'https://example.com/ads.list',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late db.Database database;
  late ProviderContainer container;
  late _ClashProvidersAction providers;

  setUpAll(() async {
    home = Directory.systemTemp.createTempSync('resources-action-');
    await useAppPaths(home);
  });

  tearDownAll(() => home.deleteSync(recursive: true));

  Future<void> open({
    List<Profile> profiles = const [_manual, _subscription],
    CoreHandlerInterface? core,
  }) async {
    for (final profile in profiles) {
      await database.profiles.put(profile.toCompanion());
    }
    providers = _ClashProvidersAction();
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles(profiles)),
        clashProvidersActionProvider.overrideWith(() => providers),
        coreHandlerProvider.overrideWithValue(
          CoreController.scoped(core ?? _MockCore()),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
  }

  Future<void> uses(int profileId, ClashProvider provider) =>
      database.rulesDao.putRule(
        Rule(
          id: profileId * 100 + provider.id,
          ruleAction: RuleAction.RULE_SET,
          ruleProvider: provider.label,
          ruleTarget: 'DIRECT',
          order: 'a',
        ),
        profileId: profileId,
      );

  Future<void> update() =>
      container.read(resourcesActionProvider.notifier).autoUpdate();

  setUp(() async {
    database = db.Database(NativeDatabase.memory());
    db.database = database;
    addTearDown(database.close);
    await database.clashProvidersDao.putAll([_ads.toCompanion()]);
  });

  test('a rule set is asked for only once a manual profile uses it', () async {
    await open();
    await uses(_subscription.id, _ads);
    await update();
    expect(providers.asked, isEmpty);

    await uses(_manual.id, _ads);
    await update();
    expect(providers.asked, ['Ads']);
  });

  test('without a manual profile nothing is asked for', () async {
    await open(profiles: const [_subscription]);
    await uses(_subscription.id, _ads);
    await update();

    expect(providers.asked, isEmpty);
  });

  test('a set is due a day after its last download, and a local one '
      'never', () async {
    await open();
    await uses(_manual.id, _ads);
    const local = ClashProvider(id: 12, label: 'Local');
    await database.clashProvidersDao.putAll([local.toCompanion()]);
    await uses(_manual.id, local);
    final file = File(await _ads.path)
      ..createSync(recursive: true)
      ..writeAsStringSync('example.com');
    addTearDown(file.deleteSync);
    await update();
    expect(providers.asked, isEmpty);

    file.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));
    await update();
    expect(providers.asked, ['Ads']);
  });

  test('one that fails leaves the next its turn', () async {
    await open();
    const more = ClashProvider(
      id: 13,
      label: 'More',
      url: 'https://example.com/more.list',
      order: 1,
    );
    await database.clashProvidersDao.putAll([more.toCompanion()]);
    await uses(_manual.id, _ads);
    await uses(_manual.id, more);
    providers.error = const SocketException('gone');
    await update();

    expect(providers.asked, unorderedEquals(['Ads', 'More']));
  });

  test('an update that overlaps one running leaves it the work', () async {
    await open();
    await uses(_manual.id, _ads);
    final gate = providers.gate = Completer<void>();
    final first = update();
    await pumpEventQueue();
    await update();
    gate.complete();
    await first;
    expect(providers.asked, ['Ads']);

    await update();
    expect(providers.asked, ['Ads', 'Ads']);
  });

  test('a Core that is gone is not asked', () async {
    await open();
    await uses(_manual.id, _ads);
    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    await update();

    expect(providers.asked, isEmpty);
  });

  test('a desktop asks over a run and never without one', () async {
    final concord = await FakeConcord.open(port: 7890);
    await open(core: concord.service);
    await uses(_manual.id, _ads);
    await update();
    expect(providers.asked, isEmpty);

    await concord.start();
    container.read(runTimeProvider.notifier).value = 1;
    await update();
    expect(providers.asked, ['Ads']);
  });
}

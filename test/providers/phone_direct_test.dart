import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/fake_concord.dart';
import '../helpers/fake_phone_core.dart';
import '../helpers/preferences.dart';
import '../helpers/test_profiles.dart';

class _CommonAction extends CommonAction {
  bool? agrees = true;
  final asked = <String>[];
  int choices = 0;

  @override
  Future<bool?> showDirectConfirmation(String message) async {
    asked.add(message);
    return agrees;
  }

  @override
  Future<bool?> showHeldChoice() async {
    choices++;
    return null;
  }
}

class _SetupAction extends SetupAction {
  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {}
}

Matcher _refusedAs(NoRoute reason) => throwsA(
  isA<NoRouteException>().having((error) => error.reason, 'reason', reason),
);

const _ask = '现在没连接。这次直接下载的话，对方会看到你的真实地址。';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late HttpServer server;
  late FakePhoneCore core;
  late ProviderContainer container;
  late LoopbackHttpOverrides network;
  late _CommonAction common;
  late List<Profile> profiles;
  late db.Database testDatabase;
  String? redirect;
  void Function()? onRequest;

  setUpAll(() async {
    home = Directory.systemTemp.createTempSync('phone-direct-');
    await useAppPaths(home);
  });

  tearDownAll(() => home.deleteSync(recursive: true));

  void open() {
    common = _CommonAction()..agrees = true;
    container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        profilesProvider.overrideWith(() => TestProfiles(profiles)),
        commonActionProvider.overrideWith(() => common),
        setupActionProvider.overrideWith(_SetupAction.new),
      ],
    );
    addTearDown(container.dispose);
    container.read(commonActionProvider);
    globalState.container = container;
    network = LoopbackHttpOverrides(container, server.port)..install();
    request.attach(container.read);
    addTearDown(() => request.attach(null));
  }

  setUp(() async {
    loadAppLocalizations(const Locale('zh'));
    globalState.packageInfo = PackageInfo(
      appName: 'Myntra',
      packageName: 'com.follow.clash',
      version: '1.0.0',
      buildNumber: '1',
    );
    await mockPreferences();
    testDatabase = db.Database(NativeDatabase.memory());
    db.database = testDatabase;
    addTearDown(testDatabase.close);
    redirect = null;
    onRequest = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      onRequest?.call();
      final response = request.response;
      if (redirect case final location? when request.uri.path == '/token') {
        response
          ..statusCode = HttpStatus.found
          ..headers.set(HttpHeaders.locationHeader, location);
      } else {
        response.write('proxies: []');
      }
      response.close();
    });
    core = FakePhoneCore();
    profiles = [
      for (final name in ['a', 'b'])
        Profile.normal(
          label: name,
          url: 'https://$name.example.com/token',
        ).copyWith(autoUpdate: true, autoUpdateDuration: Duration.zero),
    ];
    open();
  });

  void connect() {
    container.read(runTimeProvider.notifier).value = 1;
  }

  ProfilesAction action() => container.read(profilesActionProvider.notifier);
  NoRoute? noRoute() => FlClashHttpOverrides.noRouteFor(container.read);
  List<String> reached() => [for (final to in network.connections) to.host];

  test('has a way out only while its tunnel is up', () {
    expect(noRoute(), NoRoute.stopped);

    connect();
    expect(noRoute(), isNull);
    container.read(serviceStartingProvider.notifier).value = true;
    expect(noRoute(), NoRoute.starting);

    container.read(serviceStartingProvider.notifier).value = false;
    container.read(runRecoveryProvider.notifier).value = (
      phase: RecoveryPhase.reconnecting,
      reason: '',
    );
    expect(noRoute(), NoRoute.held);

    container.read(runRecoveryProvider.notifier).value = (
      phase: RecoveryPhase.none,
      reason: '',
    );
    container.read(coreGuardStateProvider.notifier).value = GuardState.blocked;
    expect(noRoute(), NoRoute.guarded);
  });

  test('nothing the app sends by itself goes past the tunnel', () {
    final target = Uri.parse('https://example.com/');
    expect(
      () => FlClashHttpOverrides.findProxyFor(container, target),
      _refusedAs(NoRoute.stopped),
    );
    connect();
    expect(
      FlClashHttpOverrides.findProxyFor(container, target),
      startsWith('PROXY localhost:'),
    );
    container.read(serviceStartingProvider.notifier).value = true;
    expect(
      () => FlClashHttpOverrides.findProxyFor(container, target),
      _refusedAs(NoRoute.starting),
    );
  });

  test(
    'due updates wait while no run is up, and count as no failure',
    () async {
      await testDatabase.iconSetsDao.putAll([
        const IconSet(
          id: 1,
          name: 'icons',
          url: 'https://icons.example.com/a.json',
        ).toCompanion(),
      ]);
      await testDatabase.clashProvidersDao.putAll([
        const ClashProvider(
          id: 1,
          label: 'rules',
          url: 'https://r.example.com/a.yaml',
        ).toCompanion(),
      ]);

      await action().autoUpdateProfiles();
      await container.read(resourcesActionProvider.notifier).autoUpdate();
      expect(await common.autoUpdate(), isFalse);

      expect(common.asked, isEmpty);
      expect(network.connections, isEmpty);
      expect(core.compiled, isEmpty);
      expect(container.read(profilesProvider), profiles);
    },
  );

  test('a run that ends stops the updates not sent yet', () async {
    connect();
    onRequest = () => container.read(runTimeProvider.notifier).value = null;

    await action().autoUpdateProfiles();

    expect(reached(), ['a.example.com']);
  });

  group('a refresh by hand', () {
    test('asks first and reaches only the server it names', () async {
      await action().refreshProfile(profiles.first);
      expect(common.asked, hasLength(1));
      expect(network.connections, [(host: 'a.example.com', proxied: false)]);
    });

    test('sends nothing once turned down', () async {
      common.agrees = false;
      await action().refreshProfile(profiles.first);
      expect(common.asked, hasLength(1));
      expect(network.connections, isEmpty);
    });

    test('does not follow the server to another one', () async {
      redirect = 'https://elsewhere.example.com/nodes';
      await expectLater(
        action().refreshProfile(profiles.first),
        throwsA(
          isA<Exception>().having(
            (error) => userFacingErrorMessage(error, currentAppLocalizations),
            'message',
            currentAppLocalizations.noRouteRedirected,
          ),
        ),
      );
      expect(reached(), ['a.example.com']);
    });

    test('while the network is held back offers no way past it', () async {
      connect();
      container.read(runRecoveryProvider.notifier).value = (
        phase: RecoveryPhase.gaveUp,
        reason: '',
      );
      await action().refreshProfile(profiles.first);
      expect(common.choices, 1);
      expect(common.asked, isEmpty);
      expect(network.connections, isEmpty);
    });
  });

  group('adding a subscription', () {
    test('the first one goes out directly without asking', () async {
      profiles = [];
      open();
      expect(container.read(firstDownloadDirectProvider), isTrue);

      var requests = 0;
      onRequest = () => requests++;
      await action().addProfileFromLink(
        'http://127.0.0.1:${server.port}/token',
        navigate: false,
      );

      expect(common.asked, isEmpty);
      expect(requests, 1);
      expect(container.read(profilesProvider), hasLength(1));
      expect(container.read(firstDownloadDirectProvider), isFalse);
    });

    test('another one asks, and adds nothing once turned down', () async {
      expect(container.read(firstDownloadDirectProvider), isFalse);
      common.agrees = false;
      await action().addProfileFromLink(
        'https://new.example.com/token',
        navigate: false,
      );
      expect(common.asked, [_ask]);
      expect(network.connections, isEmpty);
      expect(container.read(profilesProvider), hasLength(2));

      common.agrees = true;
      await action().addProfilesFromLinks([
        'https://new.example.com/token',
        'https://more.example.com/token',
      ], navigate: false);
      expect(common.asked, hasLength(2));
      expect(reached(), ['new.example.com', 'more.example.com']);
      expect(container.read(profilesProvider), hasLength(4));
    });

    test('goes through the run while one is up', () async {
      connect();
      await action().addProfileFromLink(
        'http://new.example.com/token',
        navigate: false,
      );
      expect(common.asked, isEmpty);
      expect(network.connections.every((to) => to.proxied), isTrue);
    });
  });

  group('a rule set', () {
    const rules = ClashProvider(
      id: 7,
      label: 'rules',
      url: 'https://rules.example.com/a.yaml',
    );

    test('missing as a run starts waits for the run', () async {
      final providers = container.read(clashProvidersActionProvider.notifier);
      expect(await providers.prepare(rules), rules);
      expect(core.compiled, isEmpty);

      connect();
      await providers.prepare(rules);
      expect(core.compiled.single.url, rules.url);
    });

    test('updated by hand asks, then is fetched past the Core', () async {
      final resources = container.read(resourcesActionProvider.notifier);
      await common.downloadByHand(
        (direct) => resources.updateRuleProvider(rules, direct: direct),
      );
      expect(common.asked, [_ask]);
      expect(network.connections, [
        (host: 'rules.example.com', proxied: false),
      ]);
      expect(core.compiled.map((compile) => compile.url), ['']);

      await expectLater(
        resources.updateRuleProvider(rules),
        _refusedAs(NoRoute.stopped),
      );
      expect(core.compiled, hasLength(1));
    });
  });

  test('the exit is not looked up until the tunnel is up', () async {
    container.read(initProvider.notifier).value = true;
    container.listen(routeTrackerProvider, (_, _) {});
    final tracker = container.read(routeTrackerProvider.notifier)..attach();
    await pumpEventQueue();
    tracker.applySnapshot(
      const RouteSnapshot(coreEpoch: 1, routeVersion: 1, running: true),
    );
    expect(core.watches, isEmpty);
    expect(container.read(routeTrackerProvider).live, isFalse);

    core.running = true;
    connect();
    await pumpEventQueue();
    expect(container.read(routeTrackerProvider).live, isTrue);

    container.read(runTimeProvider.notifier).value = null;
    await pumpEventQueue();
    expect(container.read(routeTrackerProvider).live, isFalse);
  });
}

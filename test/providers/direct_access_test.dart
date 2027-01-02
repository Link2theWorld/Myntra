import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/fake_concord.dart';
import '../helpers/preferences.dart';
import '../helpers/test_profiles.dart';

class _CommonAction extends CommonAction {
  bool? agrees = true;
  final asked = <String>[];
  bool? triesAgain;
  final held = <String>[];

  @override
  Future<bool?> showHeldChoice() async {
    held.add('asked');
    return triesAgain;
  }

  @override
  void reconnect() => held.add('reconnect');

  @override
  void abandonRun() => held.add('disconnect');

  @override
  Future<bool?> showDirectConfirmation(String message) async {
    asked.add(message);
    return agrees;
  }
}

class _SetupAction extends SetupAction {
  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {}
}

Matcher _refusedAs(NoRoute reason) => throwsA(
  isA<NoRouteException>().having((error) => error.reason, 'reason', reason),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late HttpServer server;
  late FakeConcord concord;
  late ProviderContainer container;
  late LoopbackHttpOverrides network;
  late _CommonAction common;
  late List<Profile> profiles;
  late List<String?> served;

  setUpAll(() async {
    home = Directory.systemTemp.createTempSync('direct-access-');
    await useAppPaths(home);
  });

  tearDownAll(() => home.deleteSync(recursive: true));

  Future<void> open({bool guarded = false}) async {
    concord = await FakeConcord.open(port: 7890, guarded: guarded);
    common = _CommonAction();
    container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(
          CoreController.scoped(concord.service),
        ),
        strictModeSupportedProvider.overrideWithValue(true),
        profilesProvider.overrideWith(() => TestProfiles(profiles)),
        commonActionProvider.overrideWith(() => common),
        setupActionProvider.overrideWith(_SetupAction.new),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(commonActionProvider.notifier);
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
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    served = [];
    server.listen((request) {
      served.add(request.headers.host);
      if (request.headers.host == 'broken.example.com') {
        request.response.statusCode = HttpStatus.notFound;
      }
      request.response
        ..write('proxies: []')
        ..close();
    });
    profiles = [
      for (final name in ['a', 'b'])
        Profile.normal(
          label: name,
          url: 'https://$name.example.com/token',
        ).copyWith(autoUpdate: true, autoUpdateDuration: Duration.zero),
      Profile.normal(label: 'file'),
    ];
    await open();
  });

  ProfilesAction action() => container.read(profilesActionProvider.notifier);
  Profile saved(int index) =>
      container.read(profilesProvider).getProfile(profiles[index].id)!;
  List<String> reached() => [for (final to in network.connections) to.host];

  group('a refresh by hand with no run up', () {
    test('asks, then goes out directly', () async {
      await action().refreshProfile(profiles[0]);

      expect(common.asked, ['不连接就刷新，服务商会看到你的真实 IP。']);
      expect(network.connections, [(host: 'a.example.com', proxied: false)]);
      expect(saved(0).lastUpdateDate, isNotNull);
      expect(await (await profiles[0].file).readAsString(), 'proxies: []');
    });

    test('sends nothing when declined, and keeps what was edited', () async {
      for (final answer in [false, null]) {
        common.agrees = answer;
        await action().refreshProfile(
          profiles[0].copyWith(url: 'https://new.example.com/token'),
        );
      }

      expect(common.asked, hasLength(2));
      expect(network.connections, isEmpty);
      expect(saved(0).url, 'https://new.example.com/token');
      expect(saved(0).lastUpdateDate, isNull);
    });

    test('finishes the batch when the first subscription fails', () async {
      container
          .read(profilesProvider.notifier)
          .put(profiles.first.copyWith(url: 'http://broken.example.com/token'));
      await action().updateProfiles();

      expect(common.asked, hasLength(1));
      expect(saved(0).lastUpdateDate, isNull);
      expect(saved(1).lastUpdateDate, isNotNull);
      expect(reached().last, 'b.example.com');
    });

    test('asks once for a whole batch', () async {
      await action().updateProfiles();
      expect(common.asked, hasLength(1));
      expect(reached(), ['a.example.com', 'b.example.com']);

      network.connections.clear();
      common.agrees = false;
      await action().updateProfiles();
      expect(common.asked, hasLength(2));
      expect(network.connections, isEmpty);
    });

    test('asks again the next time', () async {
      await action().refreshProfile(profiles[0]);
      await action().refreshProfile(profiles[0]);
      expect(common.asked, hasLength(2));

      await expectLater(
        action().updateProfile(profiles[0]),
        throwsA(isA<Exception>()),
      );
      expect(network.connections, hasLength(2));
    });

    test('asks nothing when there is nothing to fetch', () async {
      container.read(profilesProvider.notifier).reorder([profiles[2]]);
      await action().updateProfiles();
      expect(common.asked, isEmpty);
    });
  });

  test('a refresh nobody asked for stays off the network', () async {
    await action().autoUpdateProfiles();
    expect(await common.autoUpdate(), isFalse);

    expect(common.asked, isEmpty);
    expect(network.connections, isEmpty);
    expect(container.read(profilesProvider), profiles);
  });

  test('a refresh over a run neither asks nor goes direct', () async {
    await concord.start();
    container.read(runTimeProvider.notifier).value = 1;
    for (final profile in profiles.take(2)) {
      container
          .read(profilesProvider.notifier)
          .put(
            profile.copyWith(url: profile.url.replaceFirst('https', 'http')),
          );
    }

    await action().refreshProfile(saved(0));
    await action().updateProfiles();
    await action().autoUpdateProfiles();
    expect(served, [
      'a.example.com',
      for (var round = 0; round < 2; round++) ...[
        'a.example.com',
        'b.example.com',
      ],
    ]);

    await common.autoUpdate();
    expect(common.asked, isEmpty);
    expect(reached(), contains('api.github.com'));
    expect(network.connections.every((to) => to.proxied), isTrue);
  });

  group('a new subscription', () {
    List<String> links(String tag) => [
      for (final name in [tag, '$tag-too'])
        'http://127.0.0.1:${server.port}/$name',
    ];

    Future<int> add(String tag) async {
      final before = container.read(profilesProvider).length;
      await action().addProfileFromLink(links('$tag-alone').first);
      await action().addProfilesFromLinks(links(tag));
      return container.read(profilesProvider).length - before;
    }

    void hold(RecoveryPhase phase) {
      container.read(runHeldProvider.notifier).value = true;
      container.read(runRecoveryProvider.notifier).value = (
        phase: phase,
        reason: '',
      );
    }

    test('downloads at a tap while the user is not connected', () async {
      expect(await add('stopped'), 3);
      expect(common.asked, isEmpty);
      expect(served, hasLength(3));
    });

    test('is fetched directly on a run that has none to carry it', () async {
      await concord.start();
      container.read(runTimeProvider.notifier).value = 1;
      container.read(profilesProvider.notifier).reorder(const []);
      await action().addProfilesFromLinks(links('first'));
      expect(container.read(profilesProvider), hasLength(2));
      expect(served, hasLength(2));
      expect(network.connections, isEmpty);
    });

    for (final phase in RecoveryPhase.values) {
      test('waits for a held run, $phase', () async {
        hold(phase);
        expect(await add('held'), 0);
        expect(served, isEmpty);
        expect(
          common.held,
          phase == RecoveryPhase.none ? isEmpty : ['asked', 'asked'],
        );
      });
    }

    test('waits for a run with no subscription picked', () async {
      hold(RecoveryPhase.gaveUp);
      container.read(profilesProvider.notifier).reorder([profiles[2]]);
      expect(container.read(currentProfileProvider), isNull);
      expect(await add('unpicked'), 0);
      expect(served, isEmpty);
    });

    test('waits for a run still coming up', () async {
      container.read(runTimeProvider.notifier).value = 1;
      expect(await add('starting'), 0);
      expect(served, isEmpty);
    });

    test('does not slip past strict mode', () async {
      container.read(strictModeProvider.notifier).value = true;
      expect(await add('strict'), 0);
      expect(served, isEmpty);
    });
  });

  group('a block that stands', () {
    Future<void> expectRefused(NoRoute reason, String message) async {
      for (final refresh in [
        () => action().refreshProfile(profiles[0]),
        action().updateProfiles,
        () => common.confirmDirect('check'),
      ]) {
        await expectLater(refresh(), _refusedAs(reason));
      }
      expect(
        userFacingErrorMessage(
          NoRouteException(reason),
          currentAppLocalizations,
        ),
        message,
      );
      expect(common.asked, isEmpty);
      expect(network.connections, isEmpty);
    }

    test('in strict mode is named', () async {
      container.read(strictModeProvider.notifier).value = true;
      await expectRefused(NoRoute.strict, '严格模式拦住了网络，请先连接或暂时放行');
    });

    test('is asked of the Helper, not taken from what was last seen', () async {
      await open(guarded: true);
      concord.helper!
        ..strictLan = const []
        ..state = 'blocked';
      expect(container.read(strictModeProvider), isNull);
      await expectRefused(NoRoute.strict, '严格模式拦住了网络，请先连接或暂时放行');
    });

    test('after a crashed run is named', () async {
      await open(guarded: true);
      concord.helper!.state = 'blocked';
      await expectRefused(NoRoute.guarded, '断网保护拦住了网络，请重新连接后再试');
    });

    for (final guarded in [true, false]) {
      test(
        'or a proxy left on for a lost run, never goes direct, but tries '
        'again or disconnects${guarded ? ', behind the block' : ''}',
        () async {
          await open(guarded: guarded);
          if (guarded) concord.helper!.state = 'blocked';
          container.read(runHeldProvider.notifier).value = true;
          container.read(runRecoveryProvider.notifier).value = (
            phase: RecoveryPhase.gaveUp,
            reason: '',
          );
          for (final (answer, done) in [
            (true, 'reconnect'),
            (false, 'disconnect'),
            (null, 'asked'),
          ]) {
            common.held.clear();
            common.triesAgain = answer;
            expect(await common.confirmDirect('check'), isNull);
            expect(common.held.last, done);
          }
          expect(common.asked, isEmpty);
          expect(network.connections, isEmpty);
        },
      );
    }

    test(
      'that an administrator opened for now leaves it to the user',
      () async {
        container.read(strictModeProvider.notifier).value = true;
        container.read(coreStatusProvider.notifier).value =
            CoreStatus.connected;

        await action().refreshProfile(profiles[0]);
        expect(common.asked, hasLength(1));
        expect(reached(), ['a.example.com']);
      },
    );
  });

  test('a run still coming up is waited for', () async {
    container.read(runTimeProvider.notifier).value = 1;
    await expectLater(
      action().refreshProfile(profiles[0]),
      _refusedAs(NoRoute.starting),
    );
    expect(common.asked, isEmpty);
    expect(network.connections, isEmpty);
  });

  test('a silent Helper lifts no strict mode already known', () async {
    await open(guarded: true);
    concord.helper!.reachable = false;
    container.read(strictModeProvider.notifier).value = true;
    await expectLater(
      common.confirmDirect('check'),
      _refusedAs(NoRoute.strict),
    );
  });
}

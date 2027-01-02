import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/home_protection.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/app_paths.dart';
import '../helpers/fake_phone_core.dart';
import '../helpers/preferences.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _SetupAction extends SetupAction {
  Exception? buildFailure;
  int proxies = 1;
  String providers = '';

  @override
  bool get reportsServiceStart => true;

  bool inPlace = true;

  @override
  bool get restartsInPlace => inPlace;

  @override
  Future<bool> requestAdmin(bool enableTun) async => true;

  @override
  Future<BuiltProfile> getProfile({
    required SetupState setupState,
    required PatchClashConfig patchConfig,
  }) async {
    if (buildFailure case final failure?) throw failure;
    return (
      yaml: 'profile: ${setupState.profileId}$providers',
      md5: '${setupState.profileId}',
      counts: (groups: 1, proxies: proxies, rules: 1),
      base: null,
    );
  }
}

const _profiles = [
  Profile(id: 1, label: 'one', autoUpdateDuration: Duration.zero),
  Profile(id: 2, label: 'two', autoUpdateDuration: Duration.zero),
];

SetupState _setupState(int? profileId) => SetupState(
  profileId: profileId,
  profileLastUpdateDate: null,
  profileType: ProfileType.file,
  addedRules: const [],
  script: null,
  overrides: const ProfileOverrides(),
  proxyGroups: const [],
  rules: const [],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late FakePhoneCore core;
  late _SetupAction setup;
  late ProviderContainer container;

  setUpAll(() async {
    home = Directory.systemTemp.createTempSync('phone-run-');
    await useAppPaths(home);
  });

  tearDownAll(() => home.deleteSync(recursive: true));

  setUp(() async {
    loadAppLocalizations(const Locale('zh'));
    await mockPreferences();
    core = FakePhoneCore();
    setup = _SetupAction();
    container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
        initProvider.overrideWithBuild((_, _) => true),
        profilesProvider.overrideWith(() => TestProfiles(_profiles)),
        currentProfileIdProvider.overrideWithBuild((_, _) => 1),
        setupActionProvider.overrideWith(() => setup),
        setupStateProvider.overrideWith((_, id) => _setupState(id)),
        networkSettingProvider.overrideWithBuild(
          (_, _) => const NetworkProps(bypassPrivateRoute: false),
        ),
      ],
    );
    container.read(setupActionProvider);
    container.listen(currentProfileIdProvider, (_, _) {});
    globalState.container = container;
  });

  tearDown(() => container.dispose());

  PhoneRunAction phoneRun() => container.read(phoneRunActionProvider.notifier);
  File config() => File('${home.path}/config.yaml');

  Future<void> connect(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(locale: Locale('zh'), child: SizedBox()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await setup.applyProfile(force: true);
      await setup.setRunning(true);
    });
    expect(phoneRun().isUp, isFalse);
    phoneRun().onStarted();
    expect(phoneRun().isUp, isTrue);
    expect(core.listens, [true]);
  }

  Future<void> tap(
    WidgetTester tester,
    void Function(CommonAction common) press,
  ) => tester.runAsync(() async {
    press(container.read(commonActionProvider.notifier));
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });

  Future<void> restart(WidgetTester tester, String answer) async {
    late final Future<void> done;
    await tester.runAsync(() async {
      done = setup.restartVpn();
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('对方会看到你的真实地址'), findsOneWidget);
    await tester.tap(find.text(answer));
    await tester.pumpAndSettle();
    await tester.runAsync(() => done);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.runAsync(() => setup.setRunning(false));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  }

  testWidgets('new settings reach the run without stopping it', (tester) async {
    await connect(tester);
    container
        .read(vpnSettingProvider.notifier)
        .update((state) => state.copyWith(ipv6: !state.ipv6));

    await tester.runAsync(setup.restartVpn);

    expect(core.listens, [true, true]);
    expect(phoneRun().isUp, isTrue);
    await close(tester);
    expect(core.listens, [true, true, false]);
  });

  testWidgets('a change of apps waits for the consent to be seen', (
    tester,
  ) async {
    await connect(tester);
    final running = container.read(runningVpnOptionsProvider);
    container
        .read(vpnSettingProvider.notifier)
        .update(
          (state) => state.copyWith.accessControlProps(
            enable: true,
            rejectList: ['com.example.bank'],
          ),
        );
    await restart(tester, '取消');
    expect(core.listens, [true]);
    expect(container.read(runningVpnOptionsProvider), running);

    final recovery = container.read(recoveryActionProvider.notifier);
    await tap(tester, (_) => recovery.reconnect());
    expect(core.listens, [true, true]);
    expect(container.read(runningVpnOptionsProvider), running);

    await restart(tester, '重启');
    expect(core.listens, [true, true, true]);
    expect(
      container.read(runningVpnOptionsProvider)?.accessControlProps.rejectList,
      ['com.example.bank'],
    );
    await close(tester);
  });

  testWidgets('an iPhone lets go of the VPN only for a user who agreed', (
    tester,
  ) async {
    setup.inPlace = false;
    await connect(tester);

    await restart(tester, '取消');
    expect(core.listens, [true]);

    await restart(tester, '重启');
    expect(core.listens, [true, false, true]);
    await close(tester);
  });

  testWidgets('settings the phone refuses go back to the ones in use', (
    tester,
  ) async {
    await connect(tester);
    final vpn = container.read(vpnSettingProvider);
    final patch = container.read(patchClashConfigProvider);
    final options = container.read(runningVpnOptionsProvider);
    container
        .read(vpnSettingProvider.notifier)
        .update((state) => state.copyWith(ipv6: !state.ipv6));
    container
        .read(patchClashConfigProvider.notifier)
        .update(
          (state) => state.copyWith.tun(stack: TunStack.system, mtu: 1400),
        );
    await tester.runAsync(setup.restartVpn);

    phoneRun()
      ..onKept()
      ..onStarted();
    await tester.pump();
    await tester.pump();

    expect(container.read(vpnSettingProvider), vpn);
    expect(container.read(patchClashConfigProvider), patch);
    expect(container.read(runningVpnOptionsProvider), options);
    expect(find.text('没改成：系统没接受新设置'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a held run shows as blocked until it carries traffic again', (
    tester,
  ) async {
    await connect(tester);

    phoneRun().onHeld(retrying: true);
    expect(
      container.read(runRecoveryProvider).phase,
      RecoveryPhase.reconnecting,
    );
    expect(container.read(lostRunBlockedProvider), isTrue);
    expect(container.read(isStartProvider), isTrue);
    expect(container.read(phoneTunnelUpProvider), isFalse);

    phoneRun().onHeld(retrying: false);
    expect(container.read(runRecoveryProvider).phase, RecoveryPhase.gaveUp);
    expect(
      HomeProtection.read(container.read, currentAppLocalizations, null).note,
      '网络先拦着，没能重新连上\n为了不露出真实地址，走 Myntra 的应用现在上不了网。',
    );

    await tap(tester, (common) => common.toggleRunning());
    expect(core.listens, [true, true]);

    phoneRun().onStarted();
    expect(container.read(runRecoveryProvider).phase, RecoveryPhase.none);
    expect(container.read(phoneTunnelUpProvider), isTrue);
    await close(tester);
  });

  testWidgets('a disconnect lets go of a held run', (tester) async {
    await connect(tester);
    phoneRun().onHeld(retrying: false);

    await tap(tester, (common) => common.abandonRun());

    expect(core.listens, [true, false]);
    expect(container.read(isStartProvider), isFalse);
    expect(container.read(runRecoveryProvider).phase, RecoveryPhase.none);
    expect(container.read(coreGuardStateProvider), GuardState.off);
    await close(tester);
  });

  testWidgets('a profile that cannot be built leaves the run as it is', (
    tester,
  ) async {
    await connect(tester);
    setup.buildFailure = const MessageException('规则写错了');
    container.read(currentProfileIdProvider.notifier).value = 2;

    await tester.runAsync(() => setup.setRunning(true, initialize: true));
    await tester.pump();
    await tester.pump();

    expect(core.configs, hasLength(1));
    expect(core.listens, isNot(contains(false)));
    expect(container.read(currentProfileIdProvider), 1);
    expect(phoneRun().isUp, isTrue);
    expect(find.text('没换成，还在用原来的：规则写错了'), findsOneWidget);
    expect(container.read(profileRefusalsProvider), {2: '规则写错了'});
    await close(tester);
  });

  testWidgets('a held run outlives a profile that cannot be built', (
    tester,
  ) async {
    await connect(tester);
    phoneRun().onHeld(retrying: true);
    setup.buildFailure = const MessageException('规则写错了');

    await tester.runAsync(() => setup.setRunning(true, initialize: true));

    expect(core.listens, isNot(contains(false)));
    expect(container.read(isStartProvider), isTrue);
    await close(tester);
  });

  testWidgets('a config the Core refuses leaves the run on the one before', (
    tester,
  ) async {
    await connect(tester);
    core.refusal = const CoreMethodException(
      code: 'config_kept',
      message: 'unsupport proxy type',
    );
    container.read(currentProfileIdProvider.notifier).value = 2;

    await tester.runAsync(() => setup.applyProfile(force: true));
    await tester.pump();
    await tester.pump();

    expect(core.configs, hasLength(2));
    expect(config().readAsStringSync(), 'profile: 1');
    expect(globalState.lastConfigMd5, '1');
    expect(container.read(currentProfileIdProvider), 1);
    expect(core.listens, [true]);
    expect(find.textContaining('没换成，还在用原来的：'), findsOneWidget);
    expect(container.read(profileRefusalsProvider).keys, [2]);
    await close(tester);
  });

  testWidgets('a profile without servers leaves the run on the one before', (
    tester,
  ) async {
    await connect(tester);
    setup
      ..proxies = 0
      ..providers = '\nproxy-providers: {}\n';
    container.read(currentProfileIdProvider.notifier).value = 2;

    await tester.runAsync(() => setup.applyProfile(force: true));
    await tester.pump();
    await tester.pump();

    expect(core.configs, hasLength(1));
    expect(config().readAsStringSync(), 'profile: 1');
    expect(container.read(currentProfileIdProvider), 1);
    expect(core.listens, [true]);
    expect(find.text('没换成，还在用原来的：这份订阅里的节点都不支持'), findsOneWidget);

    setup.providers = '\nproxy-providers:\n  a:\n    type: "http"\n';
    await tester.runAsync(() => setup.switchProfile(2));
    await tester.runAsync(() => setup.applyProfile(force: true));
    expect(core.configs, hasLength(2));
    expect(container.read(currentProfileIdProvider), 2);
    await close(tester);
  });

  testWidgets('deleting the last profile of a run asks first', (tester) async {
    await connect(tester);
    final profiles = container.read(profilesActionProvider.notifier);
    container.read(profilesProvider.notifier).reorder([_profiles.first]);
    expect(profiles.deletingEndsRun(1), isTrue);

    late final Future<void> done;
    await tester.runAsync(() async {
      done = profiles.deleteProfile(1);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('不删'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => done);

    expect(container.read(profilesProvider), hasLength(1));
    expect(core.listens, [true]);
    await close(tester);
  });
}

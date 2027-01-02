import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/concord_service.dart';
import 'package:fl_clash/core/desktop/lifecycle.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/battery.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/config/general.dart';
import 'package:fl_clash/views/config/kill_switch.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../core/desktop/fake_concord_helper.dart';
import '../core/desktop/fakes.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _Lifecycle extends Mock implements DesktopCoreLifecycleController {}

class _ConfirmedCommonAction extends CommonAction {
  @override
  Future<bool?> confirmStrictMode(List<String> lan) async => true;
}

class _Battery extends BatteryOptimizationIgnored {
  int requests = 0;

  @override
  Stream<bool> build() => const Stream.empty();

  void answer(bool ignored) => state = AsyncData(ignored);

  @override
  Future<void> request() async => requests++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(1000, 3000);
  });

  tearDown(() => container.dispose());

  Future<void> pumpGeneralView(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: GeneralView()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('asks for the battery exemption until it is there', (
    tester,
  ) async {
    final battery = _Battery();
    container.dispose();
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        batteryOptimizationIgnoredProvider.overrideWith(() => battery),
      ],
    );
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(1000, 3000);
    await pumpGeneralView(tester);
    final row = find.text(currentAppLocalizations.ignoreBatteryOptimization);
    expect(row, findsNothing, reason: 'nothing is known yet');

    battery.answer(false);
    await tester.pumpAndSettle();
    await tester.tap(row);
    expect(battery.requests, 1);
    expect(row, findsOneWidget);

    battery.answer(true);
    await tester.pumpAndSettle();
    expect(row, findsNothing);
  });

  testWidgets('a platform without battery optimization asks for nothing', (
    tester,
  ) async {
    await pumpGeneralView(tester);

    expect(
      find.text(currentAppLocalizations.ignoreBatteryOptimization),
      findsNothing,
    );
  });

  testWidgets('says when a restart comes up unblocked', (tester) async {
    await pumpGeneralView(tester);
    final l = currentAppLocalizations;
    expect(find.text(l.restartUnguarded), findsNothing);

    container.read(noBootGuardProvider.notifier).value = true;
    await tester.pumpAndSettle();
    expect(find.text(l.restartUnguarded), findsOneWidget);
    expect(find.text(l.restartUnguardedDesc), findsOneWidget);

    container
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(protectionPaused: true));
    await tester.pumpAndSettle();
    expect(find.text(l.restartUnguarded), findsNothing);
  });

  void guard({FakeConcordHelper? helper, List<Override> extra = const []}) {
    final lifecycle = _Lifecycle();
    when(() => lifecycle.crashEvents).thenAnswer((_) => const Stream.empty());
    final core = CoreController.scoped(
      ConcordService.test(
        lifecycle,
        FakeDesktopCoreTransport.connected(),
        guard: (helper ?? FakeConcordHelper()).client,
      ),
    );
    container.dispose();
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(core),
        ...extra,
      ],
    );
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(1000, 3000);
  }

  testWidgets('strict mode moves at once while the Helper is slow, wherever '
      'it was pressed, and goes back when the Helper fails', (tester) async {
    final helper = FakeConcordHelper();
    guard(
      helper: helper,
      extra: [
        commonActionProvider.overrideWith(_ConfirmedCommonAction.new),
        strictModeSupportedProvider.overrideWithValue(true),
        strictModeProvider.overrideWithBuild((_, _) => false),
      ],
    );
    await pumpGeneralView(tester);
    final row = find.widgetWithText(
      ListItem<dynamic>,
      currentAppLocalizations.strictMode,
    );
    final spinner = find.descendant(
      of: row,
      matching: find.byType(ActivityIndicator),
    );
    void shows({required bool on, required bool busy}) {
      final toggle = find.descendant(of: row, matching: find.byType(Switch));
      expect(tester.widget<Switch>(toggle).value, on);
      expect(spinner, busy ? findsOneWidget : findsNothing);
    }

    for (final error in ['guardFailed', null]) {
      final answer = Completer<void>();
      helper
        ..requests.clear()
        ..strictDelay = answer.future
        ..strictRefusal = error;
      shows(on: false, busy: false);
      unawaited(
        container.read(commonActionProvider.notifier).setStrictMode(true),
      );
      await tester.pump();
      await tester.pump();
      shows(on: true, busy: true);
      await tester.tap(row, warnIfMissed: false);
      await tester.pump();
      answer.complete();
      await tester.pumpAndSettle();
      expect(helper.requests, ['strict']);
      shows(on: error == null, busy: false);
    }
  });

  group('the local port', () {
    testWidgets('has no switch in safe mode or when unguarded', (tester) async {
      container.dispose();
      container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(TestProfiles.new),
          safeModeProvider.overrideWithValue(true),
        ],
      );
      globalState.container = container;
      container.read(viewSizeProvider.notifier).value = const Size(1000, 3000);

      await pumpGeneralView(tester);
      final l = currentAppLocalizations;
      expect(find.text(l.localPort), findsNothing);
      expect(find.text(l.port), findsOneWidget);
      expect(container.read(updateParamsProvider).mixedPort, defaultMixedPort);
    });

    testWidgets('is closed on standard desktop until it is turned on', (
      tester,
    ) async {
      await pumpGeneralView(tester);
      final l = currentAppLocalizations;
      if (!system.isDesktop) {
        expect(find.text(l.localPort), findsNothing);
        expect(find.text(l.port), findsOneWidget);
        return;
      }
      expect(find.text(l.localPort), findsOneWidget);
      expect(find.text(l.port), findsNothing);
      expect(container.read(updateParamsProvider).mixedPort, 0);

      await tester.tap(find.text(l.localPort));
      await tester.pumpAndSettle();
      expect(container.read(networkSettingProvider).localPort, isTrue);
      expect(find.text(l.port), findsOneWidget);
      expect(container.read(updateParamsProvider).mixedPort, defaultMixedPort);
    });

    testWidgets('is closed on guarded Concord until it is turned on', (
      tester,
    ) async {
      guard();
      await pumpGeneralView(tester);
      final l = currentAppLocalizations;
      expect(find.text(l.port), findsNothing);
      expect(container.read(updateParamsProvider).mixedPort, 0);

      await tester.tap(find.text(l.localPort));
      await tester.pumpAndSettle();
      expect(container.read(networkSettingProvider).localPort, isTrue);
      expect(find.text(l.port), findsOneWidget);
      expect(container.read(updateParamsProvider).mixedPort, defaultMixedPort);
    });

    testWidgets('stays open for the system proxy', (tester) async {
      guard();
      container
          .read(networkSettingProvider.notifier)
          .update((state) => state.copyWith(systemProxy: true));
      await pumpGeneralView(tester);
      final l = currentAppLocalizations;
      expect(find.text(l.localPortSystemProxy), findsOneWidget);
      expect(find.text(l.port), findsOneWidget);

      await tester.tap(find.text(l.localPort));
      await tester.pumpAndSettle();
      expect(container.read(networkSettingProvider).systemProxy, isTrue);
      expect(container.read(updateParamsProvider).mixedPort, defaultMixedPort);
    });

    testWidgets('behind the tunnel it closes with the system proxy it was '
        'kept open for', (tester) async {
      guard();
      container
          .read(networkSettingProvider.notifier)
          .update((state) => state.copyWith(systemProxy: true));
      container.read(coreGuardStateProvider.notifier).value =
          GuardState.protected;
      await pumpGeneralView(tester);
      final l = currentAppLocalizations;
      expect(find.text(l.localPortSystemProxy), findsNothing);
      expect(find.text(l.port), findsOneWidget);

      await tester.tap(find.text(l.localPort));
      await tester.pumpAndSettle();
      final setting = container.read(networkSettingProvider);
      expect(setting.localPort, isFalse);
      expect(setting.systemProxy, isFalse);
      expect(find.text(l.port), findsNothing);
      expect(container.read(updateParamsProvider).mixedPort, 0);

      await tester.tap(find.text(l.localPort));
      await tester.pumpAndSettle();
      expect(container.read(networkSettingProvider).localPort, isTrue);
      expect(container.read(networkSettingProvider).systemProxy, isFalse);
    });
  });

  testWidgets('the iPhone kill switch writes its own setting', (tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: KillSwitchItem()),
      ),
    );
    await tester.pumpAndSettle();
    final was = container.read(vpnSettingProvider).killSwitch;

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(container.read(vpnSettingProvider).killSwitch, !was);
  });

  testWidgets('offers none of the Core settings it used to', (tester) async {
    await pumpGeneralView(tester);

    expect(find.text('External controller'), findsNothing);
    final l = currentAppLocalizations;
    for (final gone in [
      l.tcpConcurrent,
      l.testUrl,
      l.addOverrideEntry,
      l.userAgent,
      l.checkCertificate,
    ]) {
      expect(find.text(gone), findsNothing);
    }
  });
}

import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod/misc.dart' show Override;
import 'package:riverpod/riverpod.dart';

import '../helpers/preferences.dart';

class MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

typedef _Install = ({String tag, bool relaunch, bool unattended});

class _RecordingCommonAction extends CommonAction {
  final installs = <_Install>[];

  @override
  Future<bool> startInstall(
    UpdateReady download, {
    required bool relaunch,
    required bool unattended,
  }) async {
    installs.add((
      tag: download.tag,
      relaunch: relaunch,
      unattended: unattended,
    ));
    return false;
  }
}

const runningVersion = '0.8.96';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockCoreHandlerInterface core;

  setUpAll(() {
    core = MockCoreHandlerInterface();
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: runningVersion,
      buildNumber: '1',
    );
  });

  setUp(() => reset(core));

  ProviderContainer buildContainer({List<Override> overrides = const []}) {
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        ...overrides,
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('CommonAction.updateMode', () {
    test('advances through every mode and wraps back to the first', () {
      final container = buildContainer();
      final action = container.read(commonActionProvider.notifier);
      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.values.first));

      final seen = <Mode>[container.read(patchClashConfigProvider).mode];
      for (var i = 0; i < Mode.values.length; i++) {
        action.updateMode();
        seen.add(container.read(patchClashConfigProvider).mode);
      }

      expect(seen.sublist(0, Mode.values.length), Mode.values);
      expect(seen.last, Mode.values.first, reason: 'wraps after the last mode');
    });
  });

  group('CommonAction.updateSpeedStatistics', () {
    test('toggles the tray title flag both ways', () {
      final container = buildContainer();
      final action = container.read(commonActionProvider.notifier);
      final initial = container.read(appSettingProvider).showTrayTitle;

      action.updateSpeedStatistics();
      expect(container.read(appSettingProvider).showTrayTitle, !initial);

      action.updateSpeedStatistics();
      expect(container.read(appSettingProvider).showTrayTitle, initial);
    });
  });

  group('CommonAction.updateTraffic', () {
    test('records the sampled traffic and the running total', () async {
      final container = buildContainer();
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(onlyStatisticsProxy: true));
      when(
        () => core.getTraffic(true),
      ).thenAnswer((_) async => const Traffic(up: 10, down: 20));
      when(
        () => core.getTotalTraffic(true),
      ).thenAnswer((_) async => const Traffic(up: 100, down: 200));

      await container.read(commonActionProvider.notifier).updateTraffic();

      expect(container.read(trafficsProvider).list.last.up, 10);
      expect(container.read(trafficsProvider).list.last.down, 20);
      expect(
        container.read(totalTrafficProvider),
        const Traffic(up: 100, down: 200),
      );
      verify(() => core.getTraffic(true)).called(1);
      verify(() => core.getTotalTraffic(true)).called(1);
    });

    test('records each node rates and adds its bytes to what it carried '
        'before', () async {
      await mockPreferences({'node_usage': '{"Tokyo":{"up":1,"down":1}}'});
      final container = buildContainer();
      container.read(nodeUsageProvider);
      await pumpEventQueue();
      when(() => core.getNodeTraffic()).thenAnswer(
        (_) async => const {
          'Tokyo': NodeTraffic(up: 5, down: 7, upload: 50, download: 70),
          'Osaka': NodeTraffic(upload: 3),
        },
      );

      await container.read(commonActionProvider.notifier).updateTraffic();

      expect(container.read(nodeSpeedsProvider), const {
        'Tokyo': Traffic(up: 5, down: 7),
      });
      expect(container.read(nodeUsageProvider), const {
        'Tokyo': Traffic(up: 51, down: 71),
        'Osaka': Traffic(up: 3),
      });

      container.read(nodeUsageProvider.notifier).reset('Tokyo');
      await pumpEventQueue();
      expect(await preferences.getNodeUsage(), const {'Osaka': Traffic(up: 3)});
    });

    test('adds the bytes of every node of a server with a quota to that '
        'server on the day they moved, hidden carriers included', () async {
      String day(DateTime at) =>
          '${at.year}-${at.month.toString().padLeft(2, '0')}'
          '-${at.day.toString().padLeft(2, '0')}';
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day - 1, 12);
      await mockPreferences({
        'server_quotas':
            '{"a.example":{"resetDay":1,"limitGb":10,'
            '"days":{"${day(now)}":5}}}',
      });
      final container = buildContainer();
      container.read(serverQuotasProvider);
      await pumpEventQueue();
      container.read(groupsProvider.notifier).value = const [
        Group(
          name: 'Myntra',
          type: GroupType.Selector,
          all: [
            Proxy(name: 'A naive', type: 'Naive', server: 'a.example'),
            Proxy(name: 'B naive', type: 'Naive', server: 'b.example'),
          ],
        ),
        Group(
          name: 'hidden',
          type: GroupType.Selector,
          hidden: true,
          all: [Proxy(name: 'A hy2', type: 'Hysteria2', server: 'a.example')],
        ),
      ];
      when(() => core.getNodeTraffic()).thenAnswer(
        (_) async => {
          'A naive': const NodeTraffic(upload: 10, download: 20),
          'A hy2': NodeTraffic(
            download: 40,
            quarterHours: {yesterday.millisecondsSinceEpoch ~/ 1000: 40},
          ),
          'B naive': const NodeTraffic(upload: 99),
        },
      );

      await container.read(commonActionProvider.notifier).updateTraffic();

      final quotas = container.read(serverQuotasProvider);
      expect(quotas.keys, ['a.example']);
      expect(quotas['a.example']!.days, {day(now): 35, day(yesterday): 40});
    });

    test('swallows a core failure and leaves the total untouched', () async {
      final container = buildContainer();
      final before = container.read(totalTrafficProvider);
      when(() => core.getTraffic(any())).thenThrow(StateError('core down'));

      await expectLater(
        container.read(commonActionProvider.notifier).updateTraffic(),
        completes,
      );
      expect(container.read(totalTrafficProvider), before);
    });

    test('does not record a total when only the total call fails', () async {
      final container = buildContainer();
      final before = container.read(totalTrafficProvider);
      when(
        () => core.getTraffic(any()),
      ).thenAnswer((_) async => const Traffic(up: 1, down: 2));
      when(() => core.getTotalTraffic(any())).thenThrow(StateError('boom'));

      await container.read(commonActionProvider.notifier).updateTraffic();

      expect(container.read(trafficsProvider).list.last.up, 1);
      expect(container.read(totalTrafficProvider), before);
    });

    test(
      'drops concurrent in-flight updates while one is in progress',
      () async {
        final container = buildContainer();
        final completer = Completer<Traffic>();
        when(() => core.getTraffic(any())).thenAnswer((_) => completer.future);
        when(
          () => core.getTotalTraffic(any()),
        ).thenAnswer((_) => completer.future);

        final first = container
            .read(commonActionProvider.notifier)
            .updateTraffic();
        final second = container
            .read(commonActionProvider.notifier)
            .updateTraffic();

        await expectLater(second, completes);
        completer.complete(const Traffic(up: 5, down: 10));
        await first;

        verify(() => core.getTraffic(any())).called(1);
        verify(() => core.getTotalTraffic(any())).called(1);
      },
    );
  });

  group('CommonAction.autoUpdate', () {
    test('returns without a network call when the setting is off', () async {
      final container = buildContainer();
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(autoUpdate: false));

      await expectLater(
        container.read(commonActionProvider.notifier).autoUpdate(),
        completion(isFalse),
      );
    });
  });

  group('CoreAction.syncProtectionPaused', () {
    Future<bool> syncRefused(GuardStatus status) async {
      final container = buildContainer();
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(protectionPaused: true));
      when(
        () => core.pauseGuard(true),
      ).thenAnswer((_) async => throw StateError('refused'));
      when(core.getGuardStatus).thenAnswer((_) async => status);

      await container.read(coreActionProvider.notifier).syncProtectionPaused();

      return container.read(appSettingProvider).protectionPaused;
    }

    test('drops a pause the Core refuses while the block holds', () async {
      expect(await syncRefused(const GuardStatus()), isFalse);
    });

    test('keeps a pause the Core already took', () async {
      expect(await syncRefused(const GuardStatus(paused: true)), isTrue);
    });
  });

  group('CommonAction ready update', () {
    late _RecordingCommonAction action;
    late ProviderContainer container;

    setUp(() {
      action = _RecordingCommonAction();
      container = buildContainer(
        overrides: [commonActionProvider.overrideWith(() => action)],
      );
      container.read(commonActionProvider);
      container.read(updateDownloadStateProvider.notifier).value =
          const UpdateReady('v9.9.9', 'setup.exe');
    });

    void setAutoUpdate(bool enabled) => container
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(autoUpdate: enabled));

    test('a deferred update installs as the app quits', () async {
      action.deferUpdateToExit();
      await action.startDeferredUpdate();

      expect(action.installs, [
        (tag: 'v9.9.9', relaunch: false, unattended: true),
      ]);
    });

    test('quitting installs nothing once automatic updates are off', () async {
      action.deferUpdateToExit();
      setAutoUpdate(false);
      await action.startDeferredUpdate();

      expect(action.installs, isEmpty);
    });

    test('turning automatic updates off cancels the deferral', () async {
      action.deferUpdateToExit();
      setAutoUpdate(false);
      setAutoUpdate(true);
      await action.startDeferredUpdate();

      expect(action.installs, isEmpty);
    });

    test('quitting installs nothing after the download is gone', () async {
      action.deferUpdateToExit();
      container.read(updateDownloadStateProvider.notifier).value = null;
      await action.startDeferredUpdate();

      expect(action.installs, isEmpty);
    });

    test('without automatic updates only the user installs', () async {
      setAutoUpdate(false);
      await action.installUpdate(unattended: true);
      expect(action.installs, isEmpty);

      await action.installUpdate();
      expect(action.installs, [
        (tag: 'v9.9.9', relaunch: true, unattended: false),
      ]);
    });
  });
}

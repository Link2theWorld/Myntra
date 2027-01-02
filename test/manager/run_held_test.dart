import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/event.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/manager/proxy_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' show setExtension;
import 'package:riverpod/misc.dart';

import '../helpers/run_harness.dart';

class _Profiles extends ProfilesAction {
  _Profiles(this.agrees);

  final bool agrees;
  int asked = 0;

  @override
  Future<bool?> showLastDeleteConfirmation() async {
    asked++;
    return agrees;
  }
}

/// Updates on a Windows computer that has no Helper, or goes back a version.
class _Updates extends CommonAction {
  _Updates({this.agrees, this.installerReopensApp = false});

  final bool? agrees;
  int asked = 0;
  int launches = 0;

  @override
  final bool installerReopensApp;

  @override
  bool get usesHelperUpdate => false;

  @override
  Future<VerifiedLaunchResult> launchWindowsInstaller(
    String path,
    String arguments, {
    required String expectedSha256,
  }) async {
    launches++;
    return VerifiedLaunchResult.launched;
  }

  @override
  Future<bool?> showUpdateGap() async {
    asked++;
    return agrees;
  }

  @override
  Future<bool> startRollback(String tag, String leaving) async => true;
}

void main() {
  // Its events run where it was first read, so not on one test's clock.
  setUpAll(() => coreEventManager);

  final banners = <String>[];

  void testRun(
    String description,
    Future<void> Function(WidgetTester tester, RunHarness app) body, {
    bool guarded = false,
    bool declines = false,
    int subscriptions = 4,
    Map<String, Object> saved = const {},
    List<Override> overrides = const [],
  }) {
    testWidgets(description, (tester) async {
      banners.clear();
      final print = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        const prefix = '[APP] banner: ';
        if (message != null && message.startsWith(prefix)) {
          banners.add(message.substring(prefix.length));
        }
      };
      try {
        final app = (await tester.runAsync(
          () => RunHarness.open(
            guarded: guarded,
            declines: declines,
            subscriptions: subscriptions,
            saved: saved,
            overrides: overrides,
          ),
        ))!;
        await body(tester, app);
        await app.kill(tester);
      } finally {
        debugPrint = print;
      }
    });
  }

  group('on the system proxy alone', () {
    testRun('a killed Core leaves it on until the run is back', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      app.crash();
      await app.until(tester, () => app.phase == RecoveryPhase.reconnecting);
      expect(app.container.read(lostRunWebHeldProvider), isTrue);
      await app.until(tester, () => app.up);
      expect(app.proxy.calls, isNot(contains('stop')));
      expect(app.proxy.port, 7890);
    });

    testRun('a run that will not come back keeps it until the user '
        'disconnects', (tester, app) async {
      await app.connect(tester);
      app.crash(comesBack: false);
      await app.wait(tester, const Duration(seconds: 2));
      expect(app.up, isFalse);
      expect(app.phase, RecoveryPhase.reconnecting);
      expect(app.proxy.calls, isEmpty);

      await app.disconnect(tester);
      await app.until(tester, () => app.proxy.port == null);
      expect(app.proxy.calls, ['stop']);
      expect(app.phase, RecoveryPhase.none);
      app.mend();
      await app.wait(tester, const Duration(seconds: 1));
      expect(app.container.read(isStartProvider), isFalse);
      expect(app.proxy.port, isNull);
    });

    testRun('turning the system proxy off still turns it off', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      app.crash(comesBack: false);
      await app.until(tester, () => app.phase == RecoveryPhase.reconnecting);
      await tester.runAsync(() async {
        app.container
            .read(networkSettingProvider.notifier)
            .update((state) => state.copyWith(systemProxy: false));
      });
      await app.until(tester, () => app.proxy.port == null);
      expect(app.phase, RecoveryPhase.reconnecting);
      expect(app.container.read(lostRunWebHeldProvider), isFalse);
    });

    testRun('a Core that will not restart leaves it on', (tester, app) async {
      await app.connect(tester);
      app.breakLaunches();
      await tester.runAsync(
        () => expectLater(
          app.container.read(coreActionProvider.notifier).restartCore(),
          throwsA(anything),
        ),
      );
      await app.wait(tester, const Duration(milliseconds: 300));
      expect(app.phase, RecoveryPhase.reconnecting);
      expect(app.proxy.calls, isNot(contains('stop')));

      app.mend();
      await app.until(tester, () => app.up);
      expect(app.proxy.port, 7890);
    });

    for (final (what, refuse) in [
      ('the Core refuses', (RunHarness app) => app.refused.add(2)),
      ('the Core stops over', (RunHarness app) => app.stopsOver.add(2)),
      ('that cannot be read', (RunHarness app) => app.unreadable.add(2)),
    ]) {
      testRun('a subscription $what leaves the run on the one it had', (
        tester,
        app,
      ) async {
        await app.connect(tester);
        refuse(app);
        await app.pick(tester, 2);
        await app.until(tester, () => app.profileId == 1 && app.up);
        await app.wait(tester, const Duration(milliseconds: 100));
        expect(app.profileId, 1);
        expect(app.applied.last, 's1');
        expect(app.proxy.calls, isNot(contains('stop')));
        expect(app.container.read(profileRefusalsProvider).keys, [2]);
        expect(banners.last, startsWith('Not switched'));
        expect(app.container.read(isStartProvider), isTrue);

        app.refused.clear();
        app.stopsOver.clear();
        app.unreadable.clear();
        await app.pick(tester, 2);
        await app.until(tester, () => app.applied.last == 's2' && app.up);
        expect(app.profileId, 2);
        expect(app.container.read(profileRefusalsProvider), isEmpty);
      });
    }

    testRun('of subscriptions picked in a row the last one that works stays', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      app.refused.add(2);
      for (final id in [2, 3, 2, 3, 4]) {
        await app.pick(tester, id);
        await tester.pump();
      }
      await app.until(
        tester,
        () => app.profileId == 4 && app.applied.last == 's4' && app.up,
      );
      await app.wait(tester, const Duration(milliseconds: 300));
      expect((app.profileId, app.applied.last), (4, 's4'));
      expect(app.proxy.calls, isNot(contains('stop')));
    });

    testRun('a run no subscription can carry is held and tried again', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      app.stopsOverAll = true;
      await app.pick(tester, 2);
      await app.until(tester, () => app.phase == RecoveryPhase.reconnecting);
      expect(app.proxy.calls, isNot(contains('stop')));

      app.stopsOverAll = false;
      await app.until(tester, () => app.up);
      expect(app.proxy.port, 7890);
    });

    testRun('a port another program has goes back to the one that works', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      app.takenPorts.add(7891);
      await tester.runAsync(() async {
        app.container
            .read(patchClashConfigProvider.notifier)
            .update((state) => state.copyWith(mixedPort: 7891));
      });
      int port() => app.container.read(patchClashConfigProvider).mixedPort;
      await app.until(tester, () => port() == 7890 && app.up);
      await app.until(tester, () => app.proxy.port == 7890);
      expect(
        banners,
        contains(
          'Not changed: Another program is using 127.0.0.1:7891. Close that '
          'program, or choose another port in Settings.',
        ),
      );
      expect(app.proxy.calls, isNot(contains('stop')));
      expect(app.service.readyMixedPort, 7890);
    });

    testRun('a download the Core refuses gives way to the one it replaced', (
      tester,
      app,
    ) async {
      final file = File(
        (await tester.runAsync(() => appPath.getProfilePath('1')))!,
      );
      Future<void> save(int server) async {
        final profile = app.container.read(profilesProvider).first;
        await profile.saveFile(
          Uint8List.fromList(RunHarness.profileText(server).codeUnits),
          validate: (_, _) async => null,
        );
      }

      await tester.runAsync(() => save(1));
      await app.connect(tester);
      app.refused.add(2);
      await tester.runAsync(() async {
        await save(2);
        expect(file.readAsStringSync(), contains('s2'));
        expect(await app.setup.applyProfile(), isFalse);
      });
      expect(file.readAsStringSync(), RunHarness.profileText(1));
      expect(app.up, isTrue);
      expect(app.proxy.calls, isNot(contains('stop')));
      expect(app.container.read(profileRefusalsProvider).keys, [1]);

      await tester.runAsync(() async {
        await save(3);
        expect(await app.setup.applyProfile(), isTrue);
      });
      expect(file.readAsStringSync(), contains('s3'));
      expect(app.applied.last, 's3');
      expect(File(setExtension(file.path, '.last')).existsSync(), isFalse);
    });

    testRun('a text the user wrote stays though the Core refuses it', (
      tester,
      app,
    ) async {
      final file = File(
        (await tester.runAsync(() => appPath.getProfilePath('1')))!,
      );
      Future<void> save(int server, {bool typed = false}) async {
        await app.container
            .read(profilesProvider)
            .first
            .saveFile(
              Uint8List.fromList(RunHarness.profileText(server).codeUnits),
              validate: (_, _) async => null,
              typed: typed,
            );
      }

      await tester.runAsync(() => save(1));
      await app.connect(tester);
      app.refused.add(3);
      await tester.runAsync(() async {
        await save(2);
        await save(3, typed: true);
        expect(await app.setup.applyProfile(), isFalse);
      });
      expect(file.readAsStringSync(), RunHarness.profileText(3));
      expect(app.up, isTrue);
      expect(app.applied.last, 's1');
      expect(app.proxy.calls, isNot(contains('stop')));
    });

    testRun('an app killed while connected comes back connected, the closed '
        'port refusing until it is, and its disconnect undoes the proxy', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      await app.kill(tester);
      expect(app.proxy.calls, isEmpty);

      await tester.runAsync(app.launch);
      await app.show(tester);
      await app.until(tester, () => app.up);
      expect(app.proxy.calls, isNot(contains('stop')));
      await app.disconnect(tester);
      await app.until(tester, () => app.proxy.port == null);

      app.proxy.calls.clear();
      await app.kill(tester);
      await tester.runAsync(app.launch);
      await app.show(tester);
      await app.wait(tester, const Duration(milliseconds: 200));
      expect(app.container.read(isStartProvider), isFalse);
      expect(app.proxy.calls, isEmpty);
    });

    testRun(
      'an update restart stays behind the closed port though its Core will not '
      'start, until the user disconnects',
      (tester, app) async {
        await app.show(tester, coreStarts: false);
        await app.until(tester, () => app.phase != RecoveryPhase.none);
        expect(app.proxy.calls, ['start 7890']);
        expect(app.container.read(isStartProvider), isFalse);

        app.mend();
        await app.until(tester, () => app.up);
        expect(app.proxy.calls, isNot(contains('stop')));
        await app.disconnect(tester);
        await app.until(tester, () => app.proxy.port == null);
      },
      saved: const {resumeAfterUpdateKey: true},
    );

    testRun('a first connect that fails holds nothing', (tester, app) async {
      app.stopsOverAll = true;
      await app.show(tester);
      await tester.runAsync(() => app.setup.setRunning(true));
      await app.wait(tester, const Duration(milliseconds: 200));
      expect(app.container.read(runHeldProvider), isFalse);
      expect(app.phase, RecoveryPhase.none);
      expect(app.proxy.calls, isEmpty);
    });

    testRun('a subscription picked while connecting is the one that comes up', (
      tester,
      app,
    ) async {
      await app.show(tester);
      await tester.runAsync(() async {
        final starting = app.setup.setRunning(true);
        app.container.read(currentProfileIdProvider.notifier).value = 3;
        expect(await starting, isTrue);
      });
      await app.until(tester, () => app.up && app.proxy.port == 7890);
      expect(app.applied.last, 's3');
    });

    testRun('a stop and a start in a row end on the last word', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      await tester.runAsync(() async {
        unawaited(app.setup.setRunning(false));
        unawaited(app.setup.setRunning(true));
        unawaited(app.setup.setRunning(false));
        await app.setup.setRunning(true);
      });
      await app.until(tester, () => app.up && app.proxy.port == 7890);
      expect(app.container.read(runHeldProvider), isTrue);
      await tester.runAsync(() async {
        unawaited(app.setup.setRunning(false));
        unawaited(app.setup.setRunning(true));
        await app.setup.setRunning(false);
      });
      await app.until(tester, () => app.proxy.port == null);
      await app.wait(tester, const Duration(milliseconds: 200));
      expect(app.container.read(runHeldProvider), isFalse);
      expect(app.container.read(isStartProvider), isFalse);
      expect(app.proxy.port, isNull);
    });

    for (final guarded in [false, true]) {
      testRun('a connect on a subscription that cannot be read says why'
          '${guarded ? ', behind the Helper' : ''}', (tester, app) async {
        app.unreadable.add(1);
        await app.show(tester);
        banners.clear();
        await tester.runAsync(() => app.setup.setRunning(true));
        await app.wait(tester, const Duration(milliseconds: 200));
        expect(app.container.read(isStartProvider), isFalse);
        expect(app.container.read(runHeldProvider), isFalse);
        expect(app.proxy.calls, isEmpty);
        expect(banners, [contains('unreadable')]);
      }, guarded: guarded);
    }

    testRun('a proxy another program takes away is back within seconds', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      app.proxy.port = null;
      await tester.pump(ProxyManager.recheckPace);
      await app.until(tester, () => app.proxy.port == 7890);

      app.proxy.port = null;
      await tester.pump(ProxyManager.recheckPace);
      await app.until(
        tester,
        () => app.container.read(systemProxyFailedProvider),
      );
      app.crash(comesBack: false);
      await app.until(tester, () => app.phase == RecoveryPhase.reconnecting);
      expect(app.container.read(lostRunWebHeldProvider), isFalse);
      await tester.runAsync(
        app.container.read(systemProxyFailedProvider.notifier).restore,
      );
      expect(app.proxy.port, 7890);
      expect(app.container.read(lostRunWebHeldProvider), isTrue);

      await app.disconnect(tester);
      await app.until(tester, () => app.proxy.port == null);
      app.proxy.calls.clear();
      await tester.pump(ProxyManager.recheckPace);
      await app.wait(tester, const Duration(milliseconds: 100));
      expect(app.proxy.calls, isEmpty);
    });

    testRun('a run lost before the system took its proxy is not said to hold '
        'anything back', (tester, app) async {
      app.proxy.refuses = true;
      await app.show(tester);
      await tester.runAsync(() => app.setup.setRunning(true));
      await app.until(
        tester,
        () => app.container.read(systemProxyFailedProvider),
      );
      app.crash(comesBack: false);
      await app.until(tester, () => app.phase == RecoveryPhase.reconnecting);
      await app.wait(tester, const Duration(milliseconds: 100));
      expect(app.container.read(lostRunWebHeldProvider), isFalse);
    });

    testRun('a proxy the system does not take is said to be missing', (
      tester,
      app,
    ) async {
      app.proxy.refuses = true;
      await app.show(tester);
      await tester.runAsync(() => app.setup.setRunning(true));
      await app.until(
        tester,
        () => app.container.read(systemProxyFailedProvider),
      );
      expect(app.up, isTrue);
    });
  });

  group('as the app ends', () {
    /// What the widgets queued only moves on as they are pumped.
    Future<void> pumped(
      WidgetTester tester,
      RunHarness app,
      Future<void> Function() step, {
      Future<void> Function()? meanwhile,
    }) async {
      var done = false;
      await tester.runAsync(
        () async => unawaited(step().whenComplete(() => done = true)),
      );
      await meanwhile?.call();
      await app.until(tester, () => done);
    }

    Future<void> end(
      WidgetTester tester,
      RunHarness app,
      Future<void> Function(SystemAction action) how,
    ) async {
      await pumped(
        tester,
        app,
        () => how(app.container.read(systemActionProvider.notifier)),
      );
      await app.kill(tester);
    }

    Future<void> reopen(WidgetTester tester, RunHarness app) async {
      await tester.runAsync(app.launch);
      await app.show(tester);
      await app.wait(tester, const Duration(milliseconds: 200));
    }

    for (final lost in [false, true]) {
      testRun('a quit ends ${lost ? 'a lost run' : 'the run'} for good', (
        tester,
        app,
      ) async {
        await app.connect(tester);
        if (lost) {
          app.crash(comesBack: false);
          await app.until(
            tester,
            () => app.phase == RecoveryPhase.reconnecting,
          );
        }
        await end(tester, app, (action) => action.handleExit());
        expect(app.proxy.calls.last, 'stop');
        expect(app.proxy.port, isNull);

        await reopen(tester, app);
        expect(app.container.read(isStartProvider), isFalse);
        expect(app.proxy.port, isNull);
      });
    }

    testRun('a log out ends the run, whose proxy Windows takes down', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      await end(tester, app, (action) => action.handleEndSession());
      app.proxy
        ..port = null
        ..calls.clear();
      await reopen(tester, app);
      expect(app.container.read(isStartProvider), isFalse);
      expect(app.proxy.calls, isEmpty);
    });

    testRun('a log out another program refuses leaves the run as it was', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      await tester.runAsync(
        () => app.container
            .read(systemActionProvider.notifier)
            .handleEndSession(),
      );
      app.crash(comesBack: false);
      await app.until(tester, () => app.phase == RecoveryPhase.reconnecting);
      await app.wait(tester, const Duration(milliseconds: 600));
      expect(app.proxy.calls, isEmpty);

      await app.kill(tester);
      app.mend();
      await reopen(tester, app);
      await app.until(tester, () => app.up);
      expect(app.proxy.port, 7890);
    });

    for (final lost in [false, true]) {
      testRun('an update keeps the proxy of ${lost ? 'a lost run' : 'the run'} '
          'for the app it opens', (tester, app) async {
        await app.connect(tester);
        if (lost) {
          app.crash(comesBack: false);
          await app.until(
            tester,
            () => app.phase == RecoveryPhase.reconnecting,
          );
        }
        await end(tester, app, (action) => action.exitForUpdate());
        expect(app.proxy.port, 7890);

        app.mend();
        await reopen(tester, app);
        await app.until(tester, () => app.up);
        expect(app.proxy.calls, isNot(contains('stop')));
      });
    }

    testRun(
      'an app with no subscription left takes up no run',
      (tester, app) async {
        await app.show(tester);
        await app.wait(tester, const Duration(milliseconds: 200));
        expect(app.container.read(runHeldProvider), isFalse);
        expect(app.proxy.calls, isEmpty);
      },
      saved: const {runHeldKey: true},
      subscriptions: 0,
    );

    for (final (what, updates, launches, port) in [
      (
        'that opens the app again keeps the proxy',
        () => _Updates(installerReopensApp: true),
        1,
        7890,
      ),
      ('that may not takes it along', () => _Updates(agrees: true), 1, null),
      ('that may not waits for a yes', () => _Updates(agrees: false), 0, 7890),
    ]) {
      testRun('an installer $what', (tester, app) async {
        await app.connect(tester);
        final action =
            app.container.read(commonActionProvider.notifier) as _Updates;
        const download = UpdateReady('v9.9.9', 'setup.exe', sha256: 'x');
        await pumped(
          tester,
          app,
          () =>
              action.startInstall(download, relaunch: true, unattended: false),
        );
        expect(action.asked, action.installerReopensApp ? 0 : 1);
        expect(action.launches, launches);
        expect(app.proxy.port, port);
        if (launches == 0) return;

        await end(tester, app, (action) => action.exitForUpdate());
        expect(app.proxy.port, port);
        await reopen(tester, app);
        await app.until(tester, () => app.up);
        expect(app.proxy.port, 7890);
      }, overrides: [commonActionProvider.overrideWith(updates)]);
    }

    testRun('an older version put back finds no proxy, but a run to bring '
        'back', (tester, app) async {
      globalState.packageInfo = PackageInfo(
        appName: 'Myntra',
        packageName: 'com.follow.clash',
        version: '5.3.0',
        buildNumber: '1',
      );
      await app.connect(tester);
      final l = currentAppLocalizations;
      final question = find.textContaining(l.updateGapConfirm);
      await pumped(
        tester,
        app,
        () => app.container
            .read(commonActionProvider.notifier)
            .rollback('v5.2.0'),
        meanwhile: () async {
          await app.until(tester, () => question.evaluate().isNotEmpty);
          await app.wait(tester, const Duration(milliseconds: 400));
          await tester.tap(find.text(l.rollback));
        },
      );
      await app.kill(tester);
      expect(app.proxy.port, isNull);

      await reopen(tester, app);
      await app.until(tester, () => app.up);
      expect(app.proxy.port, 7890);
    }, overrides: [commonActionProvider.overrideWith(_Updates.new)]);

    testRun('an update of a stopped app starts nothing', (tester, app) async {
      await app.show(tester);
      await end(tester, app, (action) => action.exitForUpdate());
      await reopen(tester, app);
      expect(app.container.read(isStartProvider), isFalse);
      expect(app.proxy.calls, isEmpty);
    });

    testRun('an update leaves the block standing and a quit opens it', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      await end(tester, app, (action) => action.exitForUpdate());
      expect(app.helper!.state, isNot('exposed'));

      await reopen(tester, app);
      await app.until(tester, () => app.up);
      await end(tester, app, (action) => action.handleExit());
      expect(app.helper!.state, 'exposed');
    }, guarded: true);
  });

  group('deleting the subscription in use', () {
    Future<void> delete(WidgetTester tester, RunHarness app, int id) =>
        tester.runAsync(
          () => app.container
              .read(profilesActionProvider.notifier)
              .deleteProfile(id),
        );
    List<int> left(RunHarness app) => [
      for (final profile in app.container.read(profilesProvider)) profile.id,
    ];

    testRun('moves the run first', (tester, app) async {
      await app.connect(tester);
      await delete(tester, app, 1);
      expect(left(app), [2, 3, 4]);
      await app.until(tester, () => app.up && app.applied.last == 's2');
      expect(app.proxy.calls, isNot(contains('stop')));
    });

    testRun('keeps it when the next one will not run', (tester, app) async {
      await app.connect(tester);
      app.refused.add(2);
      await delete(tester, app, 1);
      expect(left(app), [1, 2, 3, 4]);
      expect(app.profileId, 1);
      await app.until(tester, () => app.up);
      expect(banners.last, startsWith("The next one doesn't work"));
    });

    for (final agrees in [true, false]) {
      final action = _Profiles(agrees);
      testRun('asks before the last one goes, and ${agrees ? 'then' : 'never'} '
          'disconnects', (tester, app) async {
        await app.connect(tester);
        for (final id in [2, 3, 4]) {
          await delete(tester, app, id);
        }
        expect(action.asked, 0);
        await delete(tester, app, 1);
        expect(action.asked, 1);
        expect(left(app), agrees ? isEmpty : [1]);
        expect(app.container.read(runHeldProvider), !agrees);
        if (agrees) {
          await app.until(tester, () => app.proxy.port == null);
        } else {
          expect(app.proxy.calls, isEmpty);
        }
      }, overrides: [profilesActionProvider.overrideWith(() => action)]);
    }
  });

  testRun(
    'a computer whose user declined the Helper keeps its proxy too',
    (tester, app) async {
      await app.connect(tester);
      expect(app.helper!.state, isNot('protected'));
      app.crash(comesBack: false);
      await app.until(tester, () => app.phase == RecoveryPhase.reconnecting);
      expect(app.container.read(lostRunWebHeldProvider), isTrue);
      app.mend();
      await app.until(tester, () => app.up);
      app.refused.add(2);
      await app.pick(tester, 2);
      await app.until(tester, () => app.profileId == 1 && app.up);
      expect(app.proxy.calls, isNot(contains('stop')));
      await app.disconnect(tester);
      await app.until(tester, () => app.proxy.port == null);
    },
    guarded: true,
    declines: true,
  );

  group('behind the block', () {
    testRun('a refused subscription leaves the run protected', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      app.refused.add(2);
      await app.pick(tester, 2);
      await app.until(tester, () => app.profileId == 1 && app.up);
      expect(app.helper!.state, 'protected');
      expect(app.helper!.requests, isNot(contains('pause')));
    }, guarded: true);

    testRun('an app killed while connected comes back without opening it', (
      tester,
      app,
    ) async {
      await app.connect(tester);
      await app.kill(tester);
      app.helper!.state = 'blocked';
      await tester.runAsync(app.launch);
      await app.show(tester);
      await app.until(tester, () => app.up);
      expect(app.helper!.state, 'protected');
      expect(app.helper!.requests, isNot(contains('pause')));

      await app.disconnect(tester);
      expect(app.helper!.state, 'exposed');
    }, guarded: true);

    for (final held in [null, false]) {
      testRun(
        held == null
            ? 'a block an older version left standing is taken for a run it '
                  'lost'
            : 'a block that stands after a restart opens for a stopped app',
        (tester, app) async {
          app.helper!
            ..installed = true
            ..state = 'blocked';
          await app.show(tester);
          await app.wait(tester, const Duration(milliseconds: 300));
          expect(app.up, held == null);
          expect(app.helper!.state, held == null ? 'protected' : 'exposed');
        },
        guarded: true,
        saved: {runHeldKey: ?held},
      );
    }
  });
}

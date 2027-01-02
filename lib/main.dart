import 'dart:async';
import 'dart:io';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/pages/error.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_api/rust_api.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'application.dart';
import 'bootstrap.dart';
import 'common/app_data.dart';
import 'common/common.dart';
import 'common/preferences_store.dart';
import 'common/window.dart';

void main() => unawaited(runApplication());

Future<void> runApplication({
  ({CoreController Function() core, Directory root})? concord,
}) {
  return runZonedGuarded(
        () async {
          WidgetsFlutterBinding.ensureInitialized();
          FlutterError.onError = (details) {
            Future.microtask(() {
              commonPrint.log(
                'exception: ${details.exception} stack: ${details.stack}',
                logLevel: LogLevel.warning,
              );
            });
          };
          try {
            if (concord != null) {
              enableConcordEdition();
              AppPath.configureConcord(concord.root);
            }
            if (concord != null || Platform.isWindows || Platform.isLinux) {
              SharedPreferencesStorePlatform.instance =
                  AtomicFilePreferencesStore(appPath.sharedPreferencesPath);
            }
            await RustLib.init();
            final version = await system.init();
            final container = await bootstrap.init(
              version,
              concordCore: concord?.core(),
            );
            if (concord == null) await FlClashHttpOverrides.trustCoreRoots();
            HttpOverrides.global = FlClashHttpOverrides(container);
            request.attach(container.read);
            runApp(
              UncontrolledProviderScope(
                container: container,
                child: const Application(),
              ),
            );
          } catch (e, s) {
            _leftHeldRun = await _readHeldRun();
            runApp(initFailureApp(e, s));
            unawaited(window?.showInitFailure(onExit: _exitAfterInitFailure));
          }
        },
        (error, stack) {
          FlutterError.reportError(
            FlutterErrorDetails(exception: error, stack: stack),
          );
        },
      ) ??
      Future.value();
}

@visibleForTesting
Widget initFailureApp(Object error, StackTrace stack) {
  commonPrint.log('Startup failed: $error\n$stack', logLevel: LogLevel.error);
  return InitErrorApp(
    error: error,
    stack: stack,
    onClearData: clearAppData,
    onExit: _exitAfterInitFailure,
  );
}

bool _leftHeldRun = false;

Future<bool> _readHeldRun() async {
  if (!appPath.isConcord) return false;
  try {
    return await preferences.hasResumeAfterUpdate() ||
        await preferences.isRunHeld() == true;
  } catch (_) {
    return false;
  }
}

/// An app that cannot open has no button to disconnect with.
Future<void> _releaseHeldRun() async {
  if (!_leftHeldRun) return;
  for (final release in <Future<Object?> Function()>[
    const NativeSystemProxy().stop,
    CoreController.concord('').stopListener,
    () => preferences.saveRunHeld(false),
    preferences.clearResumeAfterUpdate,
  ]) {
    try {
      await release().timeout(const Duration(seconds: 5));
    } catch (error) {
      commonPrint.log(
        'Letting go of the run failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
  }
}

Future<void> _exitAfterInitFailure() async {
  await _releaseHeldRun();
  await system.exit();
  window?.forceExit();
}

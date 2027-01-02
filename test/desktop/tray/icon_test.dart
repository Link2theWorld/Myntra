import 'dart:io';

import 'package:fl_clash/desktop/tray/icon.dart';
import 'package:fl_clash/desktop/tray/status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const failed = TrayRecovery.failed;
  const connecting = TrayRecovery.connecting;
  final cases = <(String, TrayStatus, TrayIcon)>[
    ('safe mode', const TrayStatus(isSafeMode: true), TrayIcon.safeMode),
    (
      'safe mode before a broken guard',
      const TrayStatus(
        isSafeMode: true,
        isConnected: true,
        isGuardBroken: true,
      ),
      TrayIcon.safeMode,
    ),
    (
      'connected without its guard',
      const TrayStatus(isConnected: true, isGuardBroken: true, isBlocked: true),
      TrayIcon.unprotected,
    ),
    (
      'strict without its guard',
      const TrayStatus(isStrict: true, isPaused: true, isGuardBroken: true),
      TrayIcon.unprotected,
    ),
    (
      'broken off without its guard',
      const TrayStatus(recovery: failed, isPaused: true, isGuardBroken: true),
      TrayIcon.unprotected,
    ),
    (
      'a broken guard that guards nothing',
      const TrayStatus(isPaused: true, isGuardBroken: true),
      TrayIcon.plain,
    ),
    ('not connected', const TrayStatus(), TrayIcon.unprotected),
    (
      'not connected, before the app has started',
      const TrayStatus(isStarted: false),
      TrayIcon.plain,
    ),
    (
      'not connected, on purpose',
      const TrayStatus(isPaused: true),
      TrayIcon.plain,
    ),
    (
      'strict, and holding everything back',
      const TrayStatus(isStrict: true, isBlocked: true),
      TrayIcon.blocked,
    ),
    (
      'strict, and holding nothing back',
      const TrayStatus(isStrict: true),
      TrayIcon.unprotected,
    ),
    (
      'broken off, and held back',
      const TrayStatus(recovery: connecting, isBlocked: true),
      TrayIcon.blocked,
    ),
    (
      'broken off, and nothing held back',
      const TrayStatus(recovery: connecting),
      TrayIcon.unprotected,
    ),
    (
      'connected, and everything blocked',
      const TrayStatus(isConnected: true, isBlocked: true),
      TrayIcon.blocked,
    ),
    (
      'connected to a server that is gone',
      const TrayStatus(isConnected: true, isServerGone: true),
      TrayIcon.blocked,
    ),
    (
      'paused, and a server that is gone',
      const TrayStatus(isPaused: true, isServerGone: true),
      TrayIcon.plain,
    ),
    ('connected', const TrayStatus(isConnected: true), TrayIcon.connected),
    (
      'connected, with the whole computer',
      const TrayStatus(isConnected: true, takesWholeComputer: true),
      TrayIcon.wholeComputer,
    ),
  ];

  for (final (name, status, icon) in cases) {
    test(name, () {
      expect(TrayIcon.of(status, isMonochrome: false), icon);
      final isColor =
          icon == TrayIcon.connected || icon == TrayIcon.wholeComputer;
      expect(
        TrayIcon.of(status, isMonochrome: true),
        isColor ? TrayIcon.plain : icon,
      );
    });
  }

  test('each of the six has its file in every size the system wants', () {
    final reached = {for (final (_, _, icon) in cases) icon};
    expect(reached, TrayIcon.values.toSet());
    for (final system in TraySystem.values) {
      for (final isMonochrome in {false, system.hasMonochrome}) {
        for (final (_, status, _) in cases) {
          final icon = TrayIcon.of(status, isMonochrome: isMonochrome);
          final file = File(icon.asset(system, isMonochrome: isMonochrome));
          expect(file.existsSync(), isTrue, reason: file.path);
          for (final scale
              in system == TraySystem.windows
                  ? const <String>[]
                  : const ['2.0x', '3.0x', '4.0x']) {
            final larger =
                '${file.parent.path}/$scale/${file.uri.pathSegments.last}';
            expect(File(larger).existsSync(), isTrue, reason: larger);
          }
        }
      }
    }
  });

  test('the assets are where Flutter puts them', () {
    expect(
      trayAssetFolder(
        TraySystem.macOS,
        '/Applications/Myntra.app/Contents/MacOS/Myntra',
      ),
      '/Applications/Myntra.app/Contents/Frameworks/App.framework/Resources/'
      'flutter_assets',
    );
    expect(
      trayAssetFolder(
        TraySystem.windows,
        r'C:\Program Files\Myntra\Myntra.exe',
      ),
      r'C:\Program Files\Myntra\data\flutter_assets',
    );
    expect(
      trayAssetFolder(TraySystem.linux, '/usr/lib/myntra/myntra'),
      '/usr/lib/myntra/data/flutter_assets',
    );
  });
}

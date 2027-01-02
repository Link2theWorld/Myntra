import 'status.dart';

enum TrayIcon {
  plain(1),
  connected(2),
  wholeComputer(3),
  safeMode(4),
  blocked(5),
  unprotected(6);

  const TrayIcon(this.number);

  final int number;

  factory TrayIcon.of(TrayStatus status, {required bool isMonochrome}) {
    if (status.isSafeMode) {
      return safeMode;
    }
    if (status.isGuardBroken && status.isGuarding) {
      return unprotected;
    }
    if (!status.isConnected && !status.isPaused && !_isHeldBack(status)) {
      return unprotected;
    }
    if (status.isBlocked && status.isGuarding) {
      return blocked;
    }
    if (status.isConnected && status.isServerGone) {
      return blocked;
    }
    if (!status.isConnected || isMonochrome) {
      return plain;
    }
    return status.takesWholeComputer ? wholeComputer : connected;
  }

  static bool _isHeldBack(TrayStatus status) =>
      !status.isStarted ||
      (status.isBlocked && (status.isStrict || status.isRecovering));

  String asset(TraySystem system, {required bool isMonochrome}) {
    final (folder, type) = switch (system) {
      TraySystem.macOS when isMonochrome => ('macos', 'png'),
      TraySystem.macOS || TraySystem.linux => ('unix', 'png'),
      TraySystem.windows => ('windows', 'ico'),
    };
    return 'assets/images/tray/$folder/status_$number.$type';
  }
}

/// The folder that Flutter unpacks the assets of a program into, from where the
/// program itself is. The system reads the icons there without the interface.
String trayAssetFolder(TraySystem system, String program) {
  final folder = system.paths.dirname(program);
  final beside = switch (system) {
    TraySystem.macOS => '../Frameworks/App.framework/Resources',
    TraySystem.windows || TraySystem.linux => 'data',
  };
  return system.paths.normalize(
    system.paths.join(folder, beside, 'flutter_assets'),
  );
}

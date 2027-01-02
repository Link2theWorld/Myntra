import 'package:path/path.dart' as path;

final class TrayStatus {
  final bool isSafeMode;

  final bool isStarted;
  final bool isConnected;
  final bool takesWholeComputer;
  final bool isStrict;

  /// Only once the system itself says that nothing gets out.
  final bool isBlocked;
  final bool hasGuard;
  final bool isGuardBroken;

  final bool isPaused;
  final bool isServerGone;
  final TrayRecovery recovery;

  /// False for the old setting for no proxy at all, too.
  final bool isChinaDirect;

  /// As the keyboard writes them, and nothing where the system did not take them.
  final String? showKeys;
  final String? toggleKeys;

  const TrayStatus({
    this.isSafeMode = false,
    this.isStarted = true,
    this.isConnected = false,
    this.takesWholeComputer = false,
    this.isStrict = false,
    this.isBlocked = false,
    this.hasGuard = true,
    this.isGuardBroken = false,
    this.isPaused = false,
    this.isServerGone = false,
    this.recovery = TrayRecovery.none,
    this.isChinaDirect = false,
    this.showKeys,
    this.toggleKeys,
  });

  bool get isRecovering => recovery != TrayRecovery.none;

  bool get isGuarding => isConnected || isStrict || isRecovering;
}

enum TrayRecovery { none, connecting, failed }

enum TraySystem {
  macOS,
  windows,
  linux;

  bool get hasMonochrome => this == macOS;
  bool get showsSpeed => this == macOS;

  path.Context get paths => this == windows ? path.windows : path.posix;
}

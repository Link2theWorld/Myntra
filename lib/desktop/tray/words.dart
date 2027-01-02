import 'status.dart';

/// Every text of the tray in the language of the app.
final class TrayWords {
  final String app;
  final String safeMode;
  final String reconnecting;
  final String reconnectingBlocked;
  final String notReconnected;
  final String notReconnectedBlocked;
  final String paused;
  final String notConnected;
  final String blockedUntilConnected;
  final String blocked;
  final String unprotected;
  final String serverGone;

  final String show;
  final String connect;
  final String disconnect;
  final String reconnect;
  final String global;
  final String chinaDirect;
  final String pause;
  final String allowDirect;
  final String exit;

  const TrayWords({
    required this.app,
    required this.safeMode,
    required this.reconnecting,
    required this.reconnectingBlocked,
    required this.notReconnected,
    required this.notReconnectedBlocked,
    required this.paused,
    required this.notConnected,
    required this.blockedUntilConnected,
    required this.blocked,
    required this.unprotected,
    required this.serverGone,
    required this.show,
    required this.connect,
    required this.disconnect,
    required this.reconnect,
    required this.global,
    required this.chinaDirect,
    required this.pause,
    required this.allowDirect,
    required this.exit,
  });

  /// What the mouse finds over the icon, and what a screen reader says.
  String label(TrayStatus status) {
    if (status.isSafeMode) {
      return safeMode;
    }
    final state = status.isStarted ? _state(status) : null;
    return state == null ? app : '$app - $state';
  }

  /// A strict guard comes before "not connected": that it blocks, or has failed, says
  /// more.
  String? _state(TrayStatus status) {
    final isHeldWithout = status.isStrict && !status.isConnected;
    return switch (status) {
      _ when status.isRecovering => recovery(status),
      _ when isHeldWithout && status.isBlocked => blockedUntilConnected,
      _ when status.isConnected && status.isBlocked => blocked,
      _ when status.isGuardBroken && (status.isConnected || status.isStrict) =>
        unprotected,
      _ when status.isConnected && status.isServerGone => serverGone,
      _ when status.isConnected => null,
      _ when status.isPaused => paused,
      _ => notConnected,
    };
  }

  String? recovery(TrayStatus status) => switch (status.recovery) {
    TrayRecovery.none => null,
    TrayRecovery.connecting =>
      status.isBlocked ? reconnectingBlocked : reconnecting,
    TrayRecovery.failed =>
      status.isBlocked ? notReconnectedBlocked : notReconnected,
  };
}

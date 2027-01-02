/// A link that is not [accept]ed is left for whoever listens next.
final class IncomingLink {
  final Uri uri;
  final void Function() accept;

  const IncomingLink(this.uri, this.accept);
}

enum AutostartStatus { on, off, turnedOffBySystem, needsApproval, unsupported }

abstract interface class LaunchControl {
  /// True once the program has finished launching, which it has when the window is open.
  bool get startedAtLogin;

  /// Waits for a listener, and a new one takes over from the one before. One that stops
  /// says that the program is leaving: a start after that waits for its end.
  Stream<IncomingLink> get links;

  Future<AutostartStatus> readAutostart();

  /// Once at every start: follows the program when it has moved, and leaves alone
  /// what the user turned off in the system settings.
  Future<AutostartStatus> reconcileAutostart({
    required bool wanted,
    required String version,
    String? lastWrittenVersion,
  });

  /// The user asked for it here, so it also turns on what is off in the system.
  Future<AutostartStatus> writeAutostart(bool enabled);

  Future<void> openAutostartSettings();

  /// Completes with the schemes that are really ours now.
  Future<List<String>> registerSchemes();

  Future<void> reveal(String path);

  Future<int?> readMachineDword(String key, String value);
}

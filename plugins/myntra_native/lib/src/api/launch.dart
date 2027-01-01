/// A link that is not [accept]ed is left for whoever listens next.
final class IncomingLink {
  final Uri uri;
  final void Function() accept;

  const IncomingLink(this.uri, this.accept);
}

enum AutostartStatus { on, off, turnedOffBySystem, needsApproval, unsupported }

abstract interface class LaunchControl {
  bool get startedAtLogin;

  /// Waits for a listener, and a new one takes over from the one before.
  Stream<IncomingLink> get links;

  Future<AutostartStatus> readAutostart();

  /// Once at every start: follows the program when it has moved, and leaves alone
  /// what the user turned off in the system settings.
  Future<AutostartStatus> reconcileAutostart({
    required bool wanted,
    required String version,
    String? lastWrittenVersion,
  });

  Future<AutostartStatus> writeAutostart(bool enabled);

  Future<void> openAutostartSettings();

  /// Completes with the schemes that are really ours now.
  Future<List<String>> registerSchemes();

  Future<void> reveal(String path);

  Future<int?> readMachineDword(String key, String value);
}

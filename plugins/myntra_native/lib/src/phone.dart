import 'api/channel.dart';
import 'api/common.dart';
import 'api/helper.dart';
import 'api/icons.dart';
import 'api/launch.dart';
import 'api/native.dart';
import 'api/network.dart';
import 'api/proxy.dart';
import 'api/shortcuts.dart';
import 'api/tray.dart';
import 'api/window.dart';

const _unsupported = NativeFailure(
  FailureKind.unsupported,
  'native.not-on-a-phone',
);

/// A phone has none of this, and has no library to ask. What the interface may call
/// anyway does nothing.
final class PhoneNative implements MyntraNative {
  const PhoneNative();

  @override
  Identity get identity => (
    displayName: 'Myntra',
    appId: '',
    schemes: const [],
    dataDir: '',
    cacheDir: '',
  );

  @override
  Stream<NativeLogLine> get log => const Stream.empty();

  @override
  AppWindow get window => const _PhoneWindow();

  @override
  LaunchControl get launch => const _PhoneLaunch();

  @override
  TrayControl get tray => const _PhoneTray();

  @override
  GlobalShortcuts get shortcuts => const _PhoneShortcuts();

  @override
  AppIcons get icons => const _PhoneIcons();

  @override
  ProxyControl get systemProxy => const _PhoneProxy();

  @override
  NetworkWatch get network => const _PhoneNetwork();

  @override
  CoreChannels get channels => const _PhoneChannels();

  @override
  HelperLine get helper => const _PhoneHelper();
}

final class _PhoneWindow implements AppWindow {
  const _PhoneWindow();

  @override
  WindowSnapshot get snapshot =>
      const WindowSnapshot(visible: true, focused: true, canPosition: false);

  @override
  Future<WindowSnapshot> open({
    required String title,
    required WindowLook look,
    SavedPlacement? placement,
  }) async => snapshot;

  @override
  Future<void> openFailurePage({required String title}) async {}

  @override
  Stream<WindowSnapshot> get snapshots => Stream.value(snapshot);

  @override
  Stream<SavedPlacement> get placements => const Stream.empty();

  @override
  Stream<void> get closeRequests => const Stream.empty();

  @override
  Stream<QuitRequest> get quitRequests => const Stream.empty();

  @override
  Future<void> show() async {}

  @override
  Future<void> hide() async {}

  @override
  Future<void> toggle() async {}

  @override
  Future<void> minimize() async {}

  @override
  Future<void> toggleMaximized() async {}

  @override
  Future<void> leaveFullScreen() async {}

  @override
  Future<bool> setPinned(bool pinned) async => false;

  @override
  void setLeaving(bool leaving, {bool forUpdate = false}) {}

  @override
  void setLook(WindowLook look) {}

  @override
  void setTitleBar(TitleBarShape shape) {}

  @override
  Future<SavedPlacement?> placementNow() async => null;

  @override
  Future<List<DisplayInfo>> displays() async => const [];
}

final class _PhoneLaunch implements LaunchControl {
  const _PhoneLaunch();

  @override
  bool get startedAtLogin => false;

  @override
  Stream<IncomingLink> get links => const Stream.empty();

  @override
  Future<AutostartStatus> readAutostart() async => AutostartStatus.unsupported;

  @override
  Future<AutostartStatus> reconcileAutostart({
    required bool wanted,
    required String version,
    String? lastWrittenVersion,
  }) => readAutostart();

  @override
  Future<AutostartStatus> writeAutostart(bool enabled) => readAutostart();

  @override
  Future<void> openAutostartSettings() async {}

  @override
  Future<List<String>> registerSchemes() async => const [];

  @override
  Future<void> reveal(String path) async => throw _unsupported;

  @override
  Future<int?> readMachineDword(String key, String value) async => null;
}

final class _PhoneTray implements TrayControl {
  const _PhoneTray();

  @override
  Future<TrayOutcome> present(TrayPicture picture) async => throw _unsupported;

  @override
  void setSpeed(TraySpeed? speed) {}

  @override
  Future<bool> dismiss() async => true;

  @override
  TrayPlace get place => TrayPlace.absent;

  @override
  Stream<TrayPlace> get places => Stream.value(place);

  @override
  Stream<void> get clicks => const Stream.empty();

  @override
  Stream<String> get selections => const Stream.empty();
}

final class _PhoneShortcuts implements GlobalShortcuts {
  const _PhoneShortcuts();

  @override
  Future<List<ShortcutResult>> apply(List<Shortcut> wanted) async => [
    for (final shortcut in wanted)
      (
        id: shortcut.id,
        problem: ShortcutProblem.desktopUnsupported,
        osCode: null,
        shownAs: null,
      ),
  ];

  @override
  Stream<String> get presses => const Stream.empty();

  @override
  Future<ShortcutProblem?> check(Shortcut candidate) async =>
      ShortcutProblem.desktopUnsupported;

  @override
  Future<Map<int, String>> keyLabels() async => const {};
}

final class _PhoneIcons implements AppIcons {
  const _PhoneIcons();

  @override
  Future<AppIcon> find(String program, {int? pid, required int pixels}) async =>
      (kind: AppIconKind.none, file: null);
}

final class _PhoneProxy implements ProxyControl {
  const _PhoneProxy();

  static const ProxyReport _untouched = (
    outcome: ProxyOutcome.nothingToDo,
    skipped: [],
    droppedBypass: [],
  );

  @override
  Future<ProxyReport> takeOver({
    required int port,
    required List<String> bypass,
  }) async => throw _unsupported;

  @override
  Future<ProxyReport> restore() async => _untouched;

  @override
  Future<ProxyReport> clearLeftovers({required int mixedPort}) async =>
      _untouched;

  @override
  Future<ProxyHold> inspect() async => ProxyHold.notHeld;

  @override
  Stream<ProxyNotice> get notices => const Stream.empty();
}

final class _PhoneNetwork implements NetworkWatch {
  const _PhoneNetwork();

  @override
  NetworkMoment? get latest => null;

  @override
  Stream<NetworkMoment> get moments => const Stream.empty();

  @override
  void setOwnTunnel(String? name) {}
}

final class _PhoneChannels implements CoreChannels {
  const _PhoneChannels();

  @override
  Future<CoreChannel> open() async => throw _unsupported;
}

final class _PhoneHelper implements HelperLine, HelperCall {
  const _PhoneHelper();

  @override
  HelperCall send(
    String method,
    String path, {
    String? json,
    Duration connect = const Duration(milliseconds: 300),
    required Duration within,
  }) => this;

  @override
  Future<bool> isRunning(int pid) async => false;

  @override
  Future<HelperReply> get reply async => throw _unsupported;

  @override
  void cancel() {}
}

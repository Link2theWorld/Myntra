import '../api/common.dart';
import '../api/native.dart';
import '../api/tray.dart';
import '../streams.dart';
import 'channel.dart';
import 'helper.dart';
import 'icons.dart';
import 'launch.dart';
import 'network.dart';
import 'proxy.dart';
import 'shortcuts.dart';
import 'tray.dart';
import 'window.dart';

/// Keeps the promises the real one keeps, and lets a test play the system. Without a
/// tray the window minimizes instead of hiding, what the tray and the hotkeys do to the
/// window by themselves is done here too, and who leaves does not take the system proxy
/// over any more.
final class FakeNative implements MyntraNative {
  FakeNative({
    FakeWindow? window,
    FakeLaunch? launch,
    FakeTray? tray,
    FakeNetwork? network,
  }) : window = window ?? FakeWindow(),
       launch = launch ?? FakeLaunch(),
       tray = tray ?? FakeTray(),
       network = network ?? FakeNetwork() {
    this.tray.runs = _run;
    shortcuts.runs = _run;
    this.window.onLeaving = (isLeaving) => systemProxy.isLeaving = isLeaving;
    _followTray(this.tray.place);
    this.tray.places.listen(_followTray);
  }

  @override
  Identity identity = (
    displayName: 'Myntra Concord',
    appId: 'io.github.link2theworld.myntra.concord',
    schemes: const ['myntra-concord'],
    dataDir: '/fake/data',
    cacheDir: '/fake/cache',
  );

  final _log = Waiting<NativeLogLine>();

  @override
  Stream<NativeLogLine> get log => _log.stream;

  void writeLog(NativeLogLine line) => _log.add(line);

  @override
  final FakeWindow window;

  @override
  final FakeLaunch launch;

  @override
  final FakeTray tray;

  @override
  final FakeShortcuts shortcuts = FakeShortcuts();

  @override
  final FakeIcons icons = FakeIcons();

  @override
  final FakeProxy systemProxy = FakeProxy();

  @override
  final FakeNetwork network;

  @override
  final FakeChannels channels = FakeChannels();

  @override
  final FakeHelper helper = FakeHelper();

  void _followTray(TrayPlace place) =>
      window.hidesByMinimizing = place != TrayPlace.present;

  void _run(Runs runs) => switch (runs) {
    Runs.notifyOnly => null,
    Runs.showWindow => window.appear(),
    Runs.toggleWindow => window.flip(),
  };
}

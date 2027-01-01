import 'channel.dart';
import 'common.dart';
import 'helper.dart';
import 'icons.dart';
import 'launch.dart';
import 'network.dart';
import 'proxy.dart';
import 'shortcuts.dart';
import 'tray.dart';
import 'window.dart';

/// A part that is never used has no thread, no window and nothing it listens to.
abstract interface class MyntraNative {
  Identity get identity;

  /// Starts with what was kept from before anybody listened, up to 200 lines.
  Stream<NativeLogLine> get log;

  AppWindow get window;
  LaunchControl get launch;
  TrayControl get tray;
  GlobalShortcuts get shortcuts;
  AppIcons get icons;
  ProxyControl get systemProxy;
  NetworkWatch get network;
  CoreChannels get channels;
  HelperLine get helper;
}

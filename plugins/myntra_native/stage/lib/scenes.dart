import 'package:myntra_native/myntra_native.dart';

import 'scene.dart';
import 'scenes/channel.dart';
import 'scenes/diagnostics.dart';
import 'scenes/helper.dart';
import 'scenes/icons.dart';
import 'scenes/launch.dart';
import 'scenes/network.dart';
import 'scenes/proxy.dart';
import 'scenes/shortcuts.dart';
import 'scenes/skeleton.dart';
import 'scenes/tray.dart';
import 'scenes/window.dart';

final Map<
  String,
  Scene Function(
    MyntraNative native,
    void Function(String event, [Json details]) report,
  )
>
scenes = {
  'channel': ChannelScene.new,
  'diagnostics': DiagnosticsScene.new,
  'helper': HelperScene.new,
  'icons': IconsScene.new,
  'launch': LaunchScene.new,
  'network': NetworkScene.new,
  'proxy': ProxyScene.new,
  'shortcuts': ShortcutsScene.new,
  'skeleton': SkeletonScene.new,
  'tray': TrayScene.new,
  'window': WindowScene.new,
};

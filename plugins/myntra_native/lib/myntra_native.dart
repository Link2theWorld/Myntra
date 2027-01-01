/// What Myntra asks of the desktop it runs on. Everything outside this package uses
/// only this file, and tests use `testing.dart` with it.
library;

import 'dart:io';

import 'src/api/native.dart';
import 'src/phone.dart';
import 'src/real/native.dart';

export 'src/api/channel.dart';
export 'src/api/common.dart';
export 'src/api/helper.dart';
export 'src/api/icons.dart';
export 'src/api/launch.dart';
export 'src/api/native.dart';
export 'src/api/network.dart';
export 'src/api/proxy.dart';
export 'src/api/shortcuts.dart';
export 'src/api/tray.dart';
export 'src/api/window.dart';
export 'src/bridge/api/diagnostics.dart';
export 'src/frames.dart';

/// [edition] is the one the program was built as, and has to be what it told the
/// library itself. In [safeMode] the system proxy, the hotkeys, the start at login
/// and the link schemes are left as they are.
Future<MyntraNative> startMyntraNative({
  required String edition,
  bool safeMode = false,
}) async => Platform.isMacOS || Platform.isWindows || Platform.isLinux
    ? startReal(edition: edition, safeMode: safeMode)
    : const PhoneNative();

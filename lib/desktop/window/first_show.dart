import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:myntra_native/myntra_native.dart';

/// A window without a picture is better than none at all.
const _patience = Duration(seconds: 2);

/// Silent is only the start at login. An update opens Myntra again the way it was.
bool startsHidden({
  required bool atLogin,
  required bool silentLaunch,
  required bool relaunchHidden,
}) => relaunchHidden || (atLogin && silentLaunch);

/// The window comes up with the first picture in it, and waits for nothing else. Hiding
/// one that was never shown takes the icon out of the Dock.
Future<void> showFirst(AppWindow window, {required bool isHidden}) async {
  if (isHidden) {
    return window.hide();
  }
  await WidgetsBinding.instance.waitUntilFirstFrameRasterized.timeout(
    _patience,
    onTimeout: () {},
  );
  await window.show();
}

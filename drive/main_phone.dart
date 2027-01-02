import 'package:fl_clash/main.dart' show runApplication;

import 'driver.dart';

/// The phone app as released, with the rig's commands open on loopback, which
/// `adb forward` reaches.
Future<void> main() async {
  await serveLeakRig(const int.fromEnvironment('LEAK_RIG_PORT'));
  await runApplication();
}

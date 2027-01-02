import 'dart:io';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/main.dart' show runApplication;
import 'package:path/path.dart' as p;

import 'driver.dart';

/// The desktop app as released, with the rig's commands open on loopback. It
/// takes the system proxy, so it runs only on a machine that is thrown away.
/// CMake, Xcode and the Windows script all look for this file name.
Future<void> main() async {
  final env = Platform.environment;
  if (env['GITHUB_ACTIONS'] != 'true' ||
      env['RUNNER_ENVIRONMENT'] != 'github-hosted') {
    stderr.writeln('This app takes the system proxy: a GitHub runner only.');
    exit(64);
  }
  await serveLeakRig(int.parse(env['LEAK_RIG_PORT']!));
  final folder = p.dirname(Platform.resolvedExecutable);
  final suffix = Platform.isWindows ? '.exe' : '';
  final core = [
    for (final name in const ['mynthe', 'concord'])
      p.join(folder, '$name$suffix'),
  ].firstWhere((path) => File(path).existsSync());
  await runApplication(
    concord: (
      core: () => CoreController.concord(core),
      root: Directory(env['LEAK_RIG_HOME']!),
    ),
  );
}

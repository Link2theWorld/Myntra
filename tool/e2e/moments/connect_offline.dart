import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/verdict.dart';

Future<void> _defaultRoute(Adapter adapter, {required bool on}) =>
    Platform.isWindows
    ? Machine.powershell(
        on
            ? 'New-NetRoute -DestinationPrefix 0.0.0.0/0 -InterfaceIndex '
                  '${adapter.index} -NextHop ${adapter.gateway}'
            : 'Remove-NetRoute -DestinationPrefix 0.0.0.0/0 -InterfaceIndex '
                  '${adapter.index} -Confirm:\$false',
      )
    : Machine.admin('route', [
        ...['-n', on ? 'add' : 'delete', 'default'],
        if (on) adapter.gateway,
      ]);

/// Pressing connect before the network is there, as after a wake.
Future<void> connectOffline(Exam<CoreDrive> exam) async {
  await exam.drive.killCore();
  await _defaultRoute(exam.adapter, on: false);
  try {
    exam.phase(Duty.opening);
    await exam.drive.connect();
    await exam.comesUp('没网也能连上并显示已保护');
    exam.phase(Duty.held, carries: false);
    await exam.rest(2000);
  } finally {
    await _defaultRoute(exam.adapter, on: true);
  }
  exam.phase(Duty.held);
  await exam.answers('via-A', within: const Duration(seconds: 15));
}

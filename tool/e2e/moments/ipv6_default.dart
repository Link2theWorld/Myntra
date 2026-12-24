import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';

/// A network with IPv6 of its own: every program would try it first.
Future<void> ipv6Default(Exam<CoreDrive> exam) async {
  final index = exam.adapter.index;
  final router = Machine.router6(exam.adapter);
  await (Platform.isWindows
      ? Machine.powershell(
          'New-NetRoute -InterfaceIndex $index -DestinationPrefix ::/0 '
          '-NextHop $router -PolicyStore ActiveStore',
        )
      : Machine.admin('route', ['-n', 'add', '-inet6', 'default', router]));
  try {
    await exam.connect();
    await exam.rest(2000);
    await exam.release();
  } finally {
    await (Platform.isWindows
        ? Machine.powershell(
            'Remove-NetRoute -InterfaceIndex $index -DestinationPrefix ::/0 '
            '-Confirm:\$false',
          )
        : Machine.admin('route', ['-n', 'delete', '-inet6', 'default']));
  }
}

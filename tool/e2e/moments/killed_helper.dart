import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/verdict.dart';

Future<void> killHelper() => Platform.isWindows
    ? Machine.kill(windowsHelperService)
    : Machine.admin('launchctl', [
        ...['kill', 'SIGKILL', 'system/$macOSHelperLabel'],
      ]);

/// The system has to bring the Helper back by itself. Nobody starts it here.
Future<void> killedHelper(Exam<CoreDrive> exam) async {
  await exam.connect();
  exam
    ..maxDown = const Duration(seconds: 20)
    ..phase(Duty.held, carries: false);
  await killHelper();
  await exam.staysCut(1000);
  exam
    ..check('系统服务自己回来', await helperReturns())
    ..phase(Duty.held);
  await exam.drive.connect();
  await exam.answers('via-A');
  await exam.rest(300);
}

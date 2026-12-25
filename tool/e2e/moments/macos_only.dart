import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/probe.dart';
import '../exam/verdict.dart';
import 'boot.dart';

Future<void> helperBootedOut(Exam<CoreDrive> exam) async {
  await exam.connect();
  exam
    ..maxDown = const Duration(seconds: 25)
    ..phase(Duty.held, carries: false);
  await bootOutMacOSHelper();
  await exam.staysCut(2000);
  await Machine.admin('launchctl', ['bootstrap', 'system', macOSDaemon]);
  exam.check('系统服务起得来', await helperReturns());
  await exam.drive.connect();
  exam.phase(Duty.held);
  await exam.answers('via-A');
}

/// The tunnel takes every account's traffic, an administrator's too.
Future<void> otherAccount(Exam<CoreDrive> exam) async {
  await exam.connect();
  for (final account in ['nobody', 'root']) {
    final answer = await exam.ask(() async {
      final result = await Process.run('sudo', [
        ...['-n', '-u', account, 'curl', '--silent', '--max-time', '4'],
        'http://$webTarget/',
      ]);
      return result.exitCode == 0 ? '${result.stdout}'.trim() : null;
    });
    exam.check('$account 的程序也走 A', answer == 'via-A', shown(answer));
  }
}

import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/probe.dart';
import '../exam/verdict.dart';

Future<void> stopWindowsHelper() async {
  await Machine.run('sc.exe', ['stop', windowsHelperService]);
  for (var i = 0; i < 120; i++) {
    final query = await Machine.run('sc.exe', ['query', windowsHelperService]);
    if (query.contains('STOPPED')) return;
    await Future<void>.delayed(const Duration(milliseconds: 500));
  }
  throw StateError('the Helper does not stop');
}

/// One on its way out could still put back what the moment takes away.
Future<void> bootOutMacOSHelper() async {
  await Machine.admin('launchctl', ['bootout', 'system/$macOSHelperLabel']);
  for (var i = 0; i < 40; i++) {
    final job = await Machine.run('sudo', [
      ...['-n', 'launchctl', 'print', 'system/$macOSHelperLabel'],
    ]);
    if (!job.contains('pid = ')) return;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  throw StateError('the Helper does not stop');
}

/// launchd refuses a job it still holds from an earlier sitting.
Future<void> startMacOSBootGuard() async {
  await Machine.admin('launchctl', [
    ...['bootout', 'system/io.github.link2theworld.myntra.bootguard'],
  ]);
  await Machine.admin('launchctl', ['bootstrap', 'system', macOSBootGuard]);
}

/// Only macOS forgets its rules at a restart, so only there are they cleared.
Future<void> boot(Exam<CoreDrive> exam) async {
  await exam.connect();
  await exam.rest(300);
  exam.phase(Duty.held, carries: false);
  await exam.drive.killCore();
  if (Platform.isWindows) {
    await stopWindowsHelper();
    await exam.staysCut(500);
    await Machine.run('sc.exe', ['start', windowsHelperService]);
  } else {
    exam.phase(Duty.open);
    await bootOutMacOSHelper();
    await Machine.admin('pfctl', ['-a', macOSAnchor, '-F', 'all']);
    await Machine.admin('pfctl', ['-d']);
    await Machine.admin('rm', ['-f', macOSToken]);
    exam.check('规则清空后网是通的', isDirect(await exam.until(isDirect)));
    await startMacOSBootGuard();
    final answer = await exam.until((answer) => answer == null);
    exam.phase(Duty.held, carries: false);
    exam.check('开机规则自己把网拦上', answer == null, shown(answer));
    await exam.staysCut(500);
    await Machine.admin('launchctl', ['bootstrap', 'system', macOSDaemon]);
  }
  exam.check('系统服务起得来', await helperReturns());
  await exam.drive.connect();
  exam.phase(Duty.held);
  await exam.answers('via-A');
  await exam.rest(300);
}

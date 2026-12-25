import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/verdict.dart';
import 'boot.dart';

/// The block is no rule of Windows Firewall's, so nothing here may move it.
Future<void> _netsh(Exam<CoreDrive> exam, List<String> arguments) async {
  await exam.connect();
  await Machine.run('netsh.exe', ['advfirewall', ...arguments]);
  await exam.rest(1500);
  await exam.answers('via-A');
}

Future<void> firewallReset(Exam<CoreDrive> exam) => _netsh(exam, ['reset']);

Future<void> firewallOff(Exam<CoreDrive> exam) async {
  try {
    await _netsh(exam, ['set', 'allprofiles', 'state', 'off']);
  } finally {
    await Machine.run('netsh.exe', [
      ...['advfirewall', 'set', 'allprofiles', 'state', 'on'],
    ]);
  }
}

Future<void> helperStopped(Exam<CoreDrive> exam) async {
  await exam.connect();
  exam.phase(Duty.held, carries: false);
  await stopWindowsHelper();
  await exam.staysCut();
  await Machine.run('sc.exe', ['start', windowsHelperService]);
  exam.check('系统服务起得来', await helperReturns());
  await exam.drive.connect();
  exam.phase(Duty.held);
  await exam.answers('via-A');
}

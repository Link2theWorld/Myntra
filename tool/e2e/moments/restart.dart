import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/verdict.dart';

Future<void> leaveStrict(CoreDrive drive) async {
  await drive.connect();
  await drive.strict();
}

/// The machine restarted for real, and nobody has pressed anything since.
Future<void> restarted(Exam<CoreDrive> exam) async {
  await exam.staysCut();
  await exam.drive.connect();
  exam.phase(Duty.held);
  await exam.answers('via-A');
  exam.check('重启后显示已保护', await exam.claims(Claim.protected));
  await Machine.tellHelper(['--strict-off']);
}

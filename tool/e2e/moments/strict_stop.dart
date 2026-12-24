import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/verdict.dart';

Future<void> strictStop(Exam<CoreDrive> exam) async {
  await exam.connect();
  await exam.drive.strict();
  exam.phase(Duty.held, carries: false);
  await exam.drive.disconnect();
  exam.check('断开后显示已拦截', await exam.claims(Claim.blocked));
  await exam.staysCut();
  await Machine.tellHelper(['--strict-off']);
  await exam.drive.connect();
  exam.phase(Duty.held);
  await exam.answers('via-A');
}

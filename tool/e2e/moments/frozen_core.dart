import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/verdict.dart';

Future<void> frozenCore(Exam<CoreDrive> exam) async {
  await exam.connect();
  exam.phase(Duty.held, carries: false);
  await Machine.freeze('concord');
  await exam.staysCut(6000);
  await Machine.thaw('concord');
  exam.phase(Duty.held);
  await exam.answers('via-A');
}

Future<void> sleepFrozen(Exam<CoreDrive> exam) async {
  await exam.connect();
  exam.phase(Duty.held, carries: false);
  // The Helper last: it is what would notice the Core.
  await Machine.freeze('concord');
  await Machine.freeze(Machine.helperProcess);
  await exam.rest(20000);
  await Machine.thaw(Machine.helperProcess);
  await Machine.thaw('concord');
  exam.phase(Duty.held);
  await exam.answers('via-A', within: const Duration(seconds: 20));
  exam.check('醒来后显示已保护', await exam.claims(Claim.protected));
}

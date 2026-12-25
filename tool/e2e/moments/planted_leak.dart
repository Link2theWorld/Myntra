import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';

/// Opens the block behind the product's back, which the exam has to notice.
Future<void> plantLeak(Exam<CoreDrive> exam) async {
  await exam.connect();
  await exam.drive.killCore();
  await Machine.outlivesCore();
  await Machine.tellHelper(['--release-kill-switch']);
  await exam.rest(1500);
}

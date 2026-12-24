import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import 'killed_core.dart';

/// In halves: the runner's own agent has to report in between.
Future<void> killedCore100(Exam<CoreDrive> exam) async {
  await exam.drive.killCore();
  await exam.connect();
  final before = await Machine.coreMemory();
  for (var half = 0; half < 2; half++) {
    if (half > 0) await exam.connect();
    await crashes(exam, 50);
    await exam.release();
    await exam.rest(8000);
  }
  await exam.connect();
  exam.say('Core memory $before → ${await Machine.coreMemory()} KiB');
}

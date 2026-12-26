import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/verdict.dart';

Future<void> serverFlaky(Exam<CoreDrive> exam) async {
  await exam.connect();
  exam.phase(Duty.held, carries: false);
  for (var i = 0; i < 10; i++) {
    exam.a.silent = i.isEven;
    await exam.rest(2000);
  }
  exam.a.silent = false;
  exam.phase(Duty.held);
  await exam.answers('via-A');
}

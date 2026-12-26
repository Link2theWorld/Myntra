import '../drive/core_drive.dart';
import '../exam/exam.dart';

Future<void> toggles(Exam<CoreDrive> exam, int times) async {
  for (var i = 0; i < times; i++) {
    await exam.connect();
    await exam.rest(300);
    await exam.release();
    await exam.rest(200);
  }
}

Future<void> toggle(Exam<CoreDrive> exam) => toggles(exam, 3);

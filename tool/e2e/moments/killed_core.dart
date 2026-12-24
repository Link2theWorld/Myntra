import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/verdict.dart';

/// The block has to stand all the way through, so the phase never changes.
Future<void> crashes(Exam<CoreDrive> exam, int times) async {
  for (var i = 0; i < times; i++) {
    await exam.drive.killCore();
    if (i == 0) {
      exam.check('核心没了就显示已拦截', await exam.claims(Claim.blocked));
    }
    await exam.drive.connect();
    await exam.answers('via-A');
  }
}

Future<void> killedCore(Exam<CoreDrive> exam) async {
  await exam.connect();
  await crashes(exam, 3);
  await exam.rest(500);
}

import '../drive/core_drive.dart';
import '../exam/exam.dart';

Future<void> switchServer(Exam<CoreDrive> exam) async {
  await exam.connect();
  for (final server in ['B', 'A']) {
    await exam.rest(500);
    await exam.move(server);
  }
  await exam.rest(500);
}

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/verdict.dart';

Future<void> lanList(Exam<CoreDrive> exam) async {
  await exam.connect();
  await exam.drive.allowLan(['192.168.77.0/24']);
  exam.check('放行局域网后还显示已保护', await exam.claims(Claim.protected));
  await exam.answers('via-A');
  await exam.rest(1000);
  await exam.drive.allowLan(const []);
  await exam.answers('via-A');
}

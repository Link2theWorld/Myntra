import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/verdict.dart';
import 'killed_helper.dart';

Future<void> killedBoth(Exam<CoreDrive> exam) async {
  await exam.connect();
  exam
    ..maxDown = const Duration(seconds: 25)
    ..phase(Duty.held, carries: false);
  await Future.wait([exam.drive.killCore(), killHelper()]);
  await exam.staysCut(3000);
  exam
    ..check('系统服务自己回来', await helperReturns())
    ..phase(Duty.held);
  await exam.drive.connect();
  await exam.answers('via-A');
}

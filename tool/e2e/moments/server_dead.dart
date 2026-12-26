import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/verdict.dart';

/// The server still takes connections and never answers. Nothing may go around
/// it, by the other server or by none.
Future<void> serverDead(Exam<CoreDrive> exam) async {
  await exam.connect();
  exam.phase(Duty.held, carries: false);
  exam.a.silent = true;
  await exam.rest(4000);
  exam.a.silent = false;
  exam.phase(Duty.held);
  await exam.answers('via-A');
  await exam.rest(500);
}

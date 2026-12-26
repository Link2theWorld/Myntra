import '../drive/app_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';

/// The Core dies while the user looks at the page. Nobody presses anything for
/// eight seconds; an app that does not come back by itself is then helped.
Future<void> killedCoreApp(Exam<AppDrive> exam) async {
  await exam.connect();
  await exam.rest(2500);
  await Machine.kill('concord');
  await exam.rest(8000);
  exam.check('自己连回来', exam.drive.started);
  await exam.drive.connect();
  await exam.answers('via-A');
}

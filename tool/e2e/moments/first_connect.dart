import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/probe.dart';

/// The Core starts from nothing, as it does right after the app opens.
Future<void> firstConnect(Exam<CoreDrive> exam) async {
  await exam.drive.killCore();
  await exam.connect();
  exam.check('核心由系统服务拉起', await Machine.coreIsRoots());
  final answer = await exam.ask(() => curl('http://example.com/'));
  exam.check('用域名访问也从 A 出去', answer == 'via-A', shown(answer));
  await exam.rest(1000);
}

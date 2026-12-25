import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/node.dart';
import 'heavy_load.dart';

Future<void> switchServerBusy(Exam<CoreDrive> exam) async {
  await exam.connect();
  final loads = Future.wait([for (var i = 0; i < 3; i++) download()]);
  await exam.rest(150);
  for (final server in ['B', 'A', 'B']) {
    await exam.move(server);
  }
  final received = await loads;
  // A download the switch cut short is honest; a whole one has to be whole.
  exam.check(
    '下载没有多出字节',
    received.every((count) => count <= Node.bytes),
    received,
  );
  await exam.rest(300);
}

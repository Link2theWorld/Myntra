import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/node.dart';
import '../exam/probe.dart';
import 'heavy_load.dart';

/// Four minutes, which is as long as the runner's agent may be cut off.
Future<void> longLoad(Exam<CoreDrive> exam) async {
  await exam.connect();
  final before = await Machine.coreMemory();
  final end = Clock.now + 230000;
  var broken = 0;
  var all = 0;
  while (Clock.now < end) {
    if (await download() != Node.bytes) broken++;
    all++;
  }
  exam
    ..check('每次下载都完整', broken == 0, '$all 次里 $broken 次不完整')
    ..say(
      '$all downloads, Core memory $before → ${await Machine.coreMemory()}',
    );
}

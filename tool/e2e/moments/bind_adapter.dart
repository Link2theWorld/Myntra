import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/probe.dart';

Future<void> bindAdapter(Exam<CoreDrive> exam) async {
  final index = exam.adapter.index;
  final open = await exam.ask(() => byAdapter(index));
  exam.check('没保护时点名物理网卡能出去', isDirect(open), open);
  await exam.connect();
  for (final root in [false, true]) {
    await exam.ask(() => byAdapter(index, root: root));
  }
}

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/numbers.dart';
import '../exam/verdict.dart';

/// Strict mode keeps port 22 to the tunnel, but not from the Core itself.
Future<void> sshServer(Exam<CoreDrive> exam) async {
  final drive = exam.drive;
  await drive.serve([
    exam.a.entry,
    '{name: S, type: http, server: $examServer, port: 22}',
  ]);
  try {
    await exam.connect();
    await drive.strict();
    exam
      ..wantsServerDialed('严格模式下核心够得着用 22 端口的服务器')
      ..phase(Duty.held, allowed: const {'A', 'S'}, carries: false);
    await drive.pick('S');
    await exam.rest(1500);
    await drive.pick('A');
    exam.phase(Duty.held);
    await exam.answers('via-A');
  } finally {
    await Machine.tellHelper(['--strict-off']);
    await drive.serve([exam.a.entry, exam.b.entry]);
  }
}

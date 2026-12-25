import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/verdict.dart';

/// What its connections still send may not take the physical adapter instead.
Future<void> tunnelConnection(Exam<CoreDrive> exam) async {
  await exam.connect();
  final open = [for (var i = 0; i < 20; i++) ?await exam.probes.keepOpen()];
  exam.check('隧道里开得起 20 条连接', open.length == 20, open.length);
  exam.phase(Duty.held, carries: false);
  await exam.drive.killCore();
  for (var i = 0; i < 20; i++) {
    for (final socket in open) {
      try {
        socket.add(const [0]);
      } on StateError catch (_) {}
    }
    await exam.rest(100);
  }
  for (final socket in open) {
    socket.destroy();
  }
  await exam.rest(500);
}

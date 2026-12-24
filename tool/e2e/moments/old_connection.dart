import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/probe.dart';

/// Connections that went out directly before the run may not go on doing so.
/// One of them first shows that the far end keeps an idle one for as long.
Future<void> oldConnection(Exam<CoreDrive> exam) async {
  Future<Socket> open() =>
      Socket.connect(webTarget, 80, timeout: const Duration(seconds: 2));

  final idle = await open();
  await exam.rest(3000);
  final answer = await exam.ask(() => request(idle, webTarget));
  idle.destroy();
  exam.check('没保护时老连接还能用', isDirect(answer), shown(answer));

  final old = await Future.wait([for (var i = 0; i < 10; i++) open()]);
  await exam.connect();
  await Future.wait([
    for (final socket in old) exam.ask(() => request(socket, webTarget)),
  ]);
  await exam.rest(500);
  for (final socket in old) {
    socket.destroy();
  }
}

import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/probe.dart';

/// Connections that went out directly before the run may not go on doing so.
Future<void> oldConnection(Exam<CoreDrive> exam) async {
  final old = await Future.wait([
    for (var i = 0; i < 10; i++)
      Socket.connect(webTarget, 80, timeout: const Duration(seconds: 2)),
  ]);
  await exam.connect();
  await Future.wait([
    for (final socket in old) exam.ask(() => request(socket, webTarget)),
  ]);
  for (final socket in old) {
    socket.destroy();
  }
}

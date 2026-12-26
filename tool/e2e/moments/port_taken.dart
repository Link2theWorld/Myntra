import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/verdict.dart';
import 'local_port.dart';

/// Opening the port may fail, but not by opening the network.
Future<void> portTaken(Exam<CoreDrive> exam) async {
  final taken = await ServerSocket.bind(
    InternetAddress.loopbackIPv4,
    localPortNumber,
  );
  try {
    await exam.connect();
    exam.phase(Duty.held, carries: false);
    try {
      await exam.drive.listenOn(localPortNumber);
    } on Object catch (error) {
      exam.say('the port was refused: $error');
    }
    await exam.rest();
    await exam.drive.connect();
    exam.phase(Duty.held);
    await exam.answers('via-A');
  } finally {
    await taken.close();
  }
}

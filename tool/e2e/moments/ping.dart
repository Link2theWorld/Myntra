import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';

Future<void> _ping(Exam<CoreDrive> exam, int times) async {
  for (var i = 0; i < times; i++) {
    final address = exam.probes.ping();
    await Machine.run('ping', [
      ...Platform.isWindows
          ? ['-n', '1', '-w', '300']
          : ['-c', '1', '-W', '300'],
      address,
    ]);
  }
}

Future<void> ping(Exam<CoreDrive> exam) async {
  await _ping(exam, 2);
  await exam.connect();
  await _ping(exam, 3);
}

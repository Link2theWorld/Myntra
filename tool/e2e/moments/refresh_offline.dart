import 'dart:async';
import 'dart:io';

import '../drive/app_drive.dart';
import '../exam/exam.dart';

/// The saved servers have all moved, so no run can bring the new list in.
Future<void> refreshOffline(Exam<AppDrive> exam) async {
  final drive = exam.drive;
  final provider = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  provider.listen((request) {
    request.response.write(AppDrive.profile([exam.a.entry]));
    unawaited(request.response.close());
  });
  try {
    final stale = await drive.saveFrom(
      'http://127.0.0.1:${provider.port}/',
      '过期的订阅',
      [exam.a.entry.replaceFirst('port: ${exam.a.port}', 'port: 9')],
    );
    await drive.use(stale);
    try {
      await drive.refresh(stale);
    } on Object catch (error) {
      exam.check('没连接时刷新得了订阅', false, error);
    }
    await exam.connect();
    await exam.rest(1000);
  } finally {
    if (drive.started) await exam.release();
    await drive.use(drive.usual);
    await provider.close(force: true);
  }
}

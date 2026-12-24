import 'package:fl_clash/core/method.dart';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/verdict.dart';

/// An administrator's word for direct access is good for one minute.
Future<void> strictExpired(Exam<CoreDrive> exam) async {
  await exam.connect();
  await exam.drive.strict();
  exam.phase(Duty.held, carries: false);
  await exam.drive.disconnect();
  await Machine.tellHelper(['--allow-direct']);
  await exam.rest(61000);
  var refused = false;
  try {
    await exam.drive.allowDirect();
  } on CoreMethodException catch (_) {
    refused = true;
  }
  exam.check('过期的许可不管用', refused);
  await exam.staysCut();
  await Machine.tellHelper(['--strict-off']);
}

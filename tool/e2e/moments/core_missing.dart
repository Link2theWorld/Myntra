import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/verdict.dart';

/// An antivirus takes the Core away while it runs.
Future<void> coreMissing(Exam<CoreDrive> exam) async {
  await exam.connect();
  exam.phase(Duty.held, carries: false);
  Future<void> move(String from, String to) => Platform.isWindows
      ? File(from).rename(to)
      : Machine.admin('mv', [from, to]);
  final core = Machine.core;
  await move(core, '$core.gone');
  try {
    await exam.drive.killCore();
    var started = true;
    try {
      await exam.drive.connect();
    } on Object catch (_) {
      started = false;
    }
    exam.check('核心没了就不该说连上了', !started);
    await exam.staysCut();
    exam.check('显示已拦截', await exam.claims(Claim.blocked));
  } finally {
    await move('$core.gone', core);
  }
  // On macOS one without an administrator's rights has stood in for it.
  await exam.drive.killCore();
  await exam.drive.connect();
  exam.phase(Duty.held);
  await exam.answers('via-A');
}

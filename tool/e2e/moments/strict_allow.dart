import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/probe.dart';
import '../exam/verdict.dart';

/// Open to all but SSH on macOS, which would show the machine's own address.
Future<void> strictAllow(Exam<CoreDrive> exam) async {
  final sshServer = (await InternetAddress.lookup('github.com')).first;
  exam.check('没保护时连得上 SSH', await reaches(sshServer, 22));
  await exam.connect();
  await exam.drive.strict();
  exam.phase(Duty.held, carries: false);
  await exam.drive.disconnect();
  await exam.staysCut(500);
  await Machine.tellHelper(['--allow-direct']);
  exam.phase(Duty.open);
  await exam.drive.allowDirect();
  final answer = await exam.until(isDirect);
  exam.check('放行后能直接上网', isDirect(answer), shown(answer));
  if (Platform.isMacOS) {
    exam.check('放行后 SSH 还是拦着', !await reaches(sshServer, 22));
  }
  await Machine.tellHelper(['--strict-off']);
  await exam.connect();
}

import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/probe.dart';
import '../exam/verdict.dart';

const localPortNumber = 17890;

Future<void> localPort(Exam<CoreDrive> exam) async {
  Future<bool> listens() =>
      reaches(InternetAddress.loopbackIPv4, localPortNumber);
  await exam.connect();
  exam.check('平时不开本地端口', !await listens());
  await exam.drive.listenOn(localPortNumber);
  final answer = await exam.ask(
    () => curl('http://$webTarget/', localPort: localPortNumber),
  );
  exam.check('走本地端口也从 A 出去', answer == 'via-A', shown(answer));
  await exam.drive.listenOn(0);
  exam
    ..check('关掉以后端口就没了', !await listens())
    ..check('关掉端口后还显示已保护', await exam.claims(Claim.protected));
}

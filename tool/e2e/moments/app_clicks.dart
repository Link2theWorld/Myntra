import 'dart:math';

import 'package:fl_clash/enum/enum.dart';

import '../drive/app_drive.dart';
import '../exam/exam.dart';
import '../exam/probe.dart';
import '../exam/verdict.dart';

/// Whatever the presses came to, the app has to end up where it says it is.
Future<void> _settles(Exam<AppDrive> exam) async {
  await exam.rest(3000);
  if (!exam.drive.started) await exam.drive.connect();
  await exam.comesUp('停手以后连得上');
  exam.phase(Duty.held, allowed: const {'A', 'B'});
  final answer = await exam.until(
    (answer) => answer?.startsWith('via-') ?? false,
  );
  exam.check('停手以后能上网', !isDirect(answer) && answer != null, shown(answer));
  await exam.rest(500);
}

Future<void> fastClicks(Exam<AppDrive> exam) async {
  exam.phase(Duty.opening);
  for (var i = 0; i < 7; i++) {
    exam.drive.press();
    await exam.rest(150);
  }
  await _settles(exam);
}

/// Two minutes of anything a hand can do, by a seed the log keeps.
Future<void> randomClicks(Exam<AppDrive> exam) async {
  final seed = DateTime.now().millisecondsSinceEpoch;
  final random = Random(seed);
  exam
    ..say('random clicks with seed $seed')
    ..phase(Duty.opening);
  final drive = exam.drive;
  final end = Clock.now + 110000;
  while (Clock.now < end) {
    switch (random.nextInt(4)) {
      case 0:
        drive.press();
      case 1:
        await drive.pick(random.nextBool() ? 'A' : 'B');
      case 2:
        drive.mode(random.nextBool() ? Mode.rule : Mode.global);
      case 3:
        await exam.rest(random.nextInt(2000));
    }
    await exam.rest(random.nextInt(600));
  }
  drive.mode(Mode.global);
  await drive.pick('A');
  await _settles(exam);
}

Future<void> switchDuringConnect(Exam<AppDrive> exam) async {
  exam.phase(Duty.opening);
  await exam.drive.connect();
  await exam.rest(200);
  await exam.drive.pick('B');
  await exam.comesUp('连接后显示已保护');
  exam.phase(Duty.held, allowed: const {'A', 'B'});
  await exam.move('B');
  await exam.rest(500);
  await exam.move('A');
}

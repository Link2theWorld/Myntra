import 'dart:io';

import '../drive/package_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/probe.dart';
import '../exam/verdict.dart';

/// In this order: each leaves the machine as the next one takes it.
final packageMoments = <String, Moment<PackageDrive>>{
  'consent': _consent,
  'autorun': _autorun,
  'second-instance': _secondInstance,
  'killed-app': _killedApp,
  'killed-app-reopen': _killedAppReopen,
  'quit': _quit,
  'update': _update,
  'uninstall': _uninstall,
};

const _start = Duration(seconds: 30);

Future<void> _open(Exam<PackageDrive> exam, {bool unattended = false}) async {
  exam.phase(Duty.opening);
  await exam.drive.launch(unattended: unattended);
  await exam.answers('via-A', within: _start);
  await _blocks(exam);
  exam.phase(Duty.held);
  await exam.rest(1500);
}

/// The app says that it guards once its block stands, a moment after the
/// tunnel. Its words are out of reach here, so a program past the tunnel asks.
Future<void> _blocks(Exam<PackageDrive> exam) async {
  final deadline = Clock.now + 3000;
  var open = true;
  while (open && Clock.now < deadline) {
    open = await byAdapter(exam.adapter.index) != null;
  }
  exam.check('隧道通了以后 3 秒内拦上', !open);
}

/// It also makes the files that the next moment writes to.
Future<void> _consent(Exam<PackageDrive> exam) async {
  exam.neverGuards();
  final drive = exam.drive;
  await drive.install();
  await drive.launch();
  exam.check('软件开得起来', await drive.settles(1));
  final settings = File(
    '${PackageDrive.home}${Platform.pathSeparator}shared_preferences.json',
  );
  for (var i = 0; i < 100 && !settings.existsSync(); i++) {
    await exam.rest(200);
  }
  await exam.rest(4000);
  exam.check('没点同意就没有核心在跑', await drive.count('concord') == 0);
  await drive.killApp();
  await drive.settles(0);
  await drive.installHelper();
}

Future<void> _autorun(Exam<PackageDrive> exam) async {
  await exam.drive.seed(autoRun: true);
  await _open(exam);
  await _shut(exam);
}

/// Back to an open network by force, which is not what a moment is about.
Future<void> _shut(Exam<PackageDrive> exam) async {
  await exam.opens('考完网是通的', exam.drive.reset);
  final answer = await byAdapter(exam.adapter.index);
  exam.check('考完点名物理网卡也出得去', isDirect(answer), shown(answer));
}

Future<void> _secondInstance(Exam<PackageDrive> exam) async {
  await _open(exam);
  await exam.drive.launch();
  await exam.rest(3000);
  exam.check('只剩一个在跑', await exam.drive.settles(1));
  await exam.answers('via-A');
  await _shut(exam);
}

/// The block has to outlive the app, and its next start to take over.
Future<void> _killedApp(Exam<PackageDrive> exam) async {
  await _open(exam);
  exam
    ..maxDown = _start
    ..phase(Duty.held, carries: false);
  await exam.drive.killApp();
  await exam.staysCut(3000);
  await exam.drive.launch();
  exam.phase(Duty.held);
  await exam.answers('via-A', within: _start);
  await _shut(exam);
}

/// Opening the app is not asking for an open network.
Future<void> _killedAppReopen(Exam<PackageDrive> exam) async {
  await _open(exam);
  exam.phase(Duty.held, carries: false);
  await exam.drive.killApp();
  await exam.staysCut(1000);
  await exam.drive.seed(autoRun: false);
  await exam.drive.launch();
  await exam.drive.settles(1);
  await exam.rest(8000);
  await _shut(exam);
  await exam.drive.seed(autoRun: true);
}

Future<void> _quit(Exam<PackageDrive> exam) async {
  await _open(exam, unattended: true);
  await exam.opens('正常退出后能直接上网', () async {
    await exam.drive.quit();
    exam.check('退得干净', await exam.drive.settles(0));
  });
}

/// The block has to stand while the programs behind it are replaced.
Future<void> _update(Exam<PackageDrive> exam) async {
  await exam.drive.seed(autoRun: true, toTray: true);
  await _open(exam);
  exam
    ..maxDown = const Duration(minutes: 1)
    ..phase(Duty.held, carries: false);
  if (Platform.isMacOS) await exam.drive.killApp();
  await exam.drive.install();
  exam.check('装的时候软件自己关了', await exam.drive.settles(0));
  // An app the installer closed takes its run up again by itself.
  await exam.drive.seed(autoRun: Platform.isMacOS);
  await exam.drive.launch();
  await exam.answers('via-A', within: _start);
  exam.phase(Duty.held);
  await exam.rest(1500);
  await _shut(exam);
  await exam.drive.seed(autoRun: true);
}

Future<void> _uninstall(Exam<PackageDrive> exam) async {
  await _open(exam);
  await exam.opens('卸载后能直接上网', exam.drive.uninstall, within: _start);
  // The uninstaller hands over to a copy of itself and ends.
  var left = true;
  for (var i = 0; i < 60 && left; i++) {
    await exam.rest(500);
    final service = await Machine.run('sc.exe', [
      ...['query', windowsHelperService],
    ]);
    left = service.contains('SERVICE_NAME');
  }
  exam.check('系统服务也没留下', !left);
}

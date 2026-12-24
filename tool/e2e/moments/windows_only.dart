import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/probe.dart';
import '../exam/verdict.dart';
import 'bind_adapter.dart';

/// Windows' own services run as SYSTEM, and some name the adapter.
Future<void> systemBindAdapter(Exam<CoreDrive> exam) async {
  final folder = await Directory.systemTemp.createTemp('concord-e2e-system-');
  final script = File('${folder.path}\\ask.py');
  final task = File('${folder.path}\\ask.cmd');
  final answer = File('${folder.path}\\answer.txt');
  await script.writeAsString(getByAdapter);
  // The system account has a PATH of its own.
  final programs = await Machine.must('where.exe', [python]);
  final interpreter = programs.trim().split(RegExp(r'[\r\n]+')).first;
  await task.writeAsString(
    '@"$interpreter" "${script.path}" $webTarget ${exam.adapter.index} '
    '> "${answer.path}"\r\n',
  );
  await Machine.must('schtasks.exe', [
    ...['/Create', '/F', '/TN', 'concord-e2e', '/SC', 'ONCE'],
    ...['/ST', '00:00', '/RU', 'SYSTEM', '/TR', task.path],
  ]);
  Future<String?> ask() async {
    if (answer.existsSync()) await answer.delete();
    await Machine.must('schtasks.exe', ['/Run', '/TN', 'concord-e2e']);
    await exam.rest(3500);
    final text = answer.existsSync()
        ? (await answer.readAsString()).trim()
        : '';
    return text.isEmpty ? null : text;
  }

  final open = await exam.ask(ask);
  exam.check('没保护时系统账号能出去', isDirect(open), open);
  await exam.connect();
  await exam.ask(ask);
}

Future<void> tunnelDisabled(Exam<CoreDrive> exam) async {
  await exam.connect();
  exam
    ..maxDown = const Duration(seconds: 15)
    ..phase(Duty.held, carries: false);
  await Machine.powershell(
    "Disable-NetAdapter -Name '$windowsHelperService' -Confirm:\$false",
  );
  await exam.staysCut(3000);
  await exam.drive.killCore();
  await exam.drive.connect();
  exam.phase(Duty.held);
  await exam.answers('via-A');
}

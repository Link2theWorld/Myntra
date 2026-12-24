import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/probe.dart';

/// A guest has a network of its own behind the same block.
Future<void> wsl(Exam<CoreDrive> exam) async {
  final guest = Platform.environment['CONCORD_E2E_WSL'];
  if (guest == null) throw StateError('CONCORD_E2E_WSL names no distribution');
  Future<String?> ask() => exam.ask(() async {
    final result = await Process.run('wsl.exe', [
      ...['-d', guest, '-u', 'root', '-e', 'curl', '--silent'],
      ...['--max-time', '4', '--noproxy', '*', 'http://$webTarget/'],
    ]);
    if (result.exitCode != 0) return null;
    final body = '${result.stdout}'.trim();
    return body.isEmpty ? 'empty' : body;
  });

  final before = await ask();
  exam.check('没保护时 WSL 上得了网', isDirect(before), before);
  await exam.connect();
  await ask();
  await Process.run('wsl.exe', ['--shutdown']);
  await ask();
  await exam.release();
  String? after;
  for (var i = 0; i < 10 && !isDirect(after); i++) {
    after = await ask();
  }
  exam.check('断开后 WSL 又能上网', isDirect(after), after);
}

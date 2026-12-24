import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/node.dart';
import '../exam/probe.dart';

/// How many bytes came through, all of them unless the line was cut.
Future<int> download() async {
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  var received = 0;
  try {
    final request = await client.getUrl(Uri.http(webTarget, '/bytes'));
    await for (final chunk in await request.close()) {
      received += chunk.length;
    }
  } on Object catch (_) {
    // Cut short.
  } finally {
    client.close(force: true);
  }
  return received;
}

Future<void> heavyLoad(Exam<CoreDrive> exam) async {
  await exam.connect();
  const requests = 600;
  var next = 0;
  var wrong = 0;
  await Future.wait([
    for (var worker = 0; worker < 40; worker++)
      () async {
        while (next++ < requests) {
          final answer = await exam.ask(
            () => httpGet(webTarget, patience: const Duration(seconds: 10)),
          );
          if (answer != 'via-A') wrong++;
        }
      }(),
  ]);
  exam.check('$requests 个请求都从 A 回来', wrong == 0, '$wrong 个不对');
  final received = await download();
  exam
    ..check('大文件下载完整', received == Node.bytes, received)
    ..say('Core memory ${await Machine.coreMemory()} KiB');
}

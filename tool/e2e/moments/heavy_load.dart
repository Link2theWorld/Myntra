import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/node.dart';
import '../exam/probe.dart';

const _stalled = Duration(seconds: 5);

/// How many bytes came through, all of them unless the line was cut. Nobody
/// tells a connection on macOS that the tunnel under it was replaced.
Future<int> download() async {
  final client = HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..connectionTimeout = _stalled;
  final from = Clock.now;
  var last = from;
  var received = 0;
  try {
    final request = await client.getUrl(Uri.http(webTarget, '/bytes'));
    final answer = await request.close().timeout(_stalled);
    await for (final chunk in answer.timeout(_stalled)) {
      received += chunk.length;
      last = Clock.now;
    }
  } on Object catch (error) {
    Machine.log(
      'a download ended at $received bytes, begun $from, last heard of $last, '
      'given up ${Clock.now}: $error',
    );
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

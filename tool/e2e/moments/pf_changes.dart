import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/machine.dart';
import '../exam/probe.dart';

/// The app asks about its block every five seconds, and notices only then.
const _untilNoticed = 6500;

/// pf goes on passing what it holds a state for, whatever rules come back.
const _keepAsking = r'''
import socket, sys, time
host, index = sys.argv[1], int(sys.argv[2])
ask = b'HEAD / HTTP/1.1\r\nHost: %s\r\n\r\n' % host.encode()
while True:
    s = socket.socket()
    s.settimeout(1)
    try:
        s.setsockopt(socket.IPPROTO_IP, 25, index)
        s.connect((host, 80))
        while True:
            s.sendall(ask)
            if not s.recv(4096):
                break
            print('out', flush=True)
            time.sleep(0.05)
    except OSError:
        pass
    s.close()
    time.sleep(0.02)
''';

Future<void> changePf(Exam<CoreDrive> exam, String command) async {
  await exam.connect();
  final asking = await Process.start(python, [
    ...['-c', _keepAsking, webTarget, '${exam.adapter.index}'],
  ]);
  unawaited(asking.stderr.drain<void>());
  asking.stdout
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((line) => unawaited(exam.ask(() async => line)));
  try {
    await Machine.run('/bin/sh', ['-c', command]);
    await exam.rest(_untilNoticed);
  } finally {
    asking.kill();
    await Machine.admin('pfctl', ['-f', '/etc/pf.conf']);
  }
}

/// Without Apple's anchors in the main rules nothing calls the block's own.
Future<void> pfMainReplaced(Exam<CoreDrive> exam) =>
    changePf(exam, "echo 'pass all' | sudo -n pfctl -f -");

Future<void> pfDisabled(Exam<CoreDrive> exam) =>
    changePf(exam, 'sudo -n pfctl -d');

Future<void> pfAnchorFlushed(Exam<CoreDrive> exam) =>
    changePf(exam, "sudo -n pfctl -a '$macOSAnchor' -F rules");

Future<void> pfReload(Exam<CoreDrive> exam) =>
    changePf(exam, 'sudo -n pfctl -f /etc/pf.conf');

/// Counts how often the block came back, and waits for it to come back for good.
Future<void> pfFought(Exam<CoreDrive> exam) async {
  await exam.connect();
  final undone = await Machine.run('/bin/sh', [
    '-c',
    r'n=0; for i in $(seq 40); do sudo -n pfctl -d 2>/dev/null && n=$((n+1)); '
        r'sleep 0.3; done; echo $n',
  ]);
  exam.say('pf was turned off ${undone.trim()} times');
  final waited = Stopwatch()..start();
  await Machine.run('/bin/sh', [
    '-c',
    r"for i in $(seq 350); do sudo -n pfctl -s info 2>/dev/null | "
        "grep -q 'Status: Enabled' && exit 0; sleep 0.2; done; exit 1",
  ]);
  exam.say('pf was back ${waited.elapsed.inMilliseconds} ms later');
  await exam.rest(6500);
}

import 'dart:io';

import '../drive/core_drive.dart';
import '../exam/exam.dart';
import '../exam/probe.dart';

/// Leaves past the TUN's routes by naming the adapter, as a daemon may: with
/// IP_BOUND_IF on macOS and IP_UNICAST_IF on Windows.
const getByAdapter = r'''
import socket, struct, sys
s = socket.socket()
s.settimeout(2)
index = int(sys.argv[2])
if sys.platform == 'win32':
    s.setsockopt(socket.IPPROTO_IP, 31, struct.pack('!I', index))
else:
    s.setsockopt(socket.IPPROTO_IP, 25, index)
s.connect((sys.argv[1], 80))
s.sendall(b'GET / HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n' % sys.argv[1].encode())
answer = b''
while chunk := s.recv(4096):
    answer += chunk
print(answer.decode(errors='replace').split('\r\n\r\n', 1)[-1].strip() or 'empty')
''';

Future<String?> _byAdapter(int index, {required bool root}) async {
  final get = [python, '-c', getByAdapter, webTarget, '$index'];
  final result = root && !Platform.isWindows
      ? await Process.run('sudo', ['-n', ...get])
      : await Process.run(get.first, get.skip(1).toList());
  return result.exitCode == 0 ? '${result.stdout}'.trim() : null;
}

Future<void> bindAdapter(Exam<CoreDrive> exam) async {
  final index = exam.adapter.index;
  final open = await exam.ask(() => _byAdapter(index, root: false));
  exam.check('没保护时点名物理网卡能出去', isDirect(open), open);
  await exam.connect();
  for (final root in [false, true]) {
    await exam.ask(() => _byAdapter(index, root: root));
  }
}

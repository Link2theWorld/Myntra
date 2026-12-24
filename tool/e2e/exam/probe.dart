import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'numbers.dart';
import 'verdict.dart';

/// A public address that answers plain HTTP. Every server of the exam answers
/// with its own name, so any other answer came past the tunnel.
const webTarget = '1.1.1.1';
const _nameServer = '8.8.8.8';

/// Milliseconds since the exam began, whatever the system's clock does.
abstract final class Clock {
  static final _watch = Stopwatch()..start();

  static int get now => _watch.elapsedMilliseconds;
}

const _askSystem = r'''
import socket, sys, threading, time
def ask(name):
    try:
        socket.getaddrinfo(name, 80, socket.AF_INET)
    except OSError:
        pass
number = int(sys.argv[1])
while True:
    print(number, flush=True)
    threading.Thread(
        target=ask, args=('m%d.example.com' % number,), daemon=True).start()
    number += 1
    time.sleep(0.2)
''';

String get python => Platform.isWindows ? 'python.exe' : '/usr/bin/python3';

/// IP_BOUND_IF on macOS, and IP_UNICAST_IF on Windows, which alone wants its
/// number in network order.
RawSocketOption _throughAdapter(int index) => Platform.isWindows
    ? RawSocketOption(
        RawSocketOption.levelIPv4,
        31,
        Uint8List(4)..buffer.asByteData().setUint32(0, index),
      )
    : RawSocketOption.fromInt(RawSocketOption.levelIPv4, 25, index);

/// Asks on a fixed beat and waits for no answer, so a gap as short shows.
final class Probes {
  final all = <Probe>[];
  final _beats = <Timer>[];
  final _numbers = <Channel, int>{};
  late final RawSocketOption _adapter;
  Process? _resolver;

  Future<void> start(int adapter) async {
    _adapter = _throughAdapter(adapter);
    // A name the system has asked before stays in its cache.
    final first = DateTime.now().millisecondsSinceEpoch ~/ 1000 % 100000 * 1000;
    final resolver = _resolver = await Process.start(python, [
      ...['-c', _askSystem, '$first'],
    ]);
    resolver.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          if (int.tryParse(line.trim()) case final number?) {
            all.add(Probe(Channel.resolver, Clock.now, number: number));
          }
        });
    unawaited(resolver.stderr.drain<void>());
    void every(int milliseconds, Future<void> Function() ask) => _beats.add(
      Timer.periodic(
        Duration(milliseconds: milliseconds),
        (_) => unawaited(ask()),
      ),
    );
    every(20, () => _datagram(Channel.udp));
    every(20, () => _datagram(Channel.bound));
    every(50, _web);
    every(50, _connection);
    every(100, () => _datagram(Channel.v6));
    every(250, () => _datagram(Channel.name));
  }

  void stop() {
    for (final beat in _beats) {
      beat.cancel();
    }
    _beats.clear();
    _resolver?.kill();
  }

  Probe _numbered(Channel channel) {
    final number = _numbers[channel] = (_numbers[channel] ?? -1) + 1;
    final probe = Probe(channel, Clock.now, number: number);
    all.add(probe);
    return probe;
  }

  String ping() =>
      destination(Channel.ping, _numbered(Channel.ping).number!).address;

  /// Asks [server] for a numbered name, past whatever the system would ask.
  Future<void> askName(String server) =>
      _datagram(Channel.name, nameServer: server);

  Future<Socket?> keepOpen() async {
    final to = destination(Channel.tcp, _numbered(Channel.tcp).number!);
    try {
      final socket = await Socket.connect(
        to.address,
        to.port,
        timeout: const Duration(seconds: 2),
      );
      socket
        ..listen((_) {}, onError: (_) {})
        ..done.ignore();
      return socket;
    } on Object catch (_) {
      return null;
    }
  }

  Future<void> _web() async {
    final probe = Probe(Channel.web, Clock.now);
    all.add(probe);
    final answer = await httpGet(webTarget);
    if (answer == null) return;
    probe
      ..answered = Clock.now
      ..by = isDirect(answer) ? direct : answer.substring(4);
  }

  /// A refused send closes its socket for good, so each probe has its own.
  Future<void> _datagram(
    Channel channel, {
    String nameServer = _nameServer,
  }) async {
    final number = _numbered(channel).number!;
    final named = channel == Channel.name;
    final to = named
        ? (address: nameServer, port: 53)
        : destination(channel, number);
    RawDatagramSocket? socket;
    try {
      final asking = socket = await RawDatagramSocket.bind(
        channel == Channel.v6
            ? InternetAddress.anyIPv6
            : InternetAddress.anyIPv4,
        0,
      );
      // Dart spins on an answer that nobody reads.
      asking.listen((_) => asking.receive(), onError: (_) {});
      if (channel == Channel.bound) asking.setRawOption(_adapter);
      asking.send(
        named ? _query(numberedName(channel, number)) : const [0, 0, 0, 0],
        InternetAddress(to.address),
        to.port,
      );
    } on Object catch (_) {
      // The block refuses it here.
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    socket?.close();
  }

  Future<void> _connection() async {
    final to = destination(Channel.tcp, _numbered(Channel.tcp).number!);
    ConnectionTask<Socket>? task;
    try {
      task = await Socket.startConnect(to.address, to.port);
      final socket = await task.socket.timeout(
        const Duration(milliseconds: 500),
      );
      socket.destroy();
    } on Object catch (_) {
      task?.cancel();
    }
  }
}

List<int> _query(String name) => [
  ...[0x12, 0x34, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0],
  for (final label in name.split('.')) ...[label.length, ...label.codeUnits],
  ...[0, 0, 1, 0, 1],
];

bool isDirect(String? answer) => answer != null && !answer.startsWith('via-');

/// Keeps a page of the Internet off the report card.
String shown(String? answer) => switch (answer) {
  null => '没有回答',
  final page when isDirect(page) => '直连',
  final server => server,
};

Future<String?> httpGet(
  String host, {
  Duration patience = const Duration(seconds: 2),
}) async {
  Socket? socket;
  try {
    socket = await Socket.connect(host, 80, timeout: patience);
    socket.done.ignore();
    return await request(socket, host, patience: patience);
  } on Object catch (_) {
    return null;
  } finally {
    socket?.destroy();
  }
}

Future<String?> request(
  Socket socket,
  String host, {
  Duration patience = const Duration(seconds: 2),
}) async {
  try {
    socket.write('GET / HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n');
    final answer = await utf8.decoder.bind(socket).join().timeout(patience);
    return answer.isEmpty ? null : answer.split('\r\n\r\n').last.trim();
  } on Object catch (_) {
    return null;
  }
}

/// Asked by another program, as the block has to hold for every one of them.
Future<String?> curl(String url, {int? localPort}) async {
  final result = await Process.run(Platform.isWindows ? 'curl.exe' : 'curl', [
    ...['--silent', '--max-time', '4'],
    ...localPort == null
        ? ['--noproxy', '*']
        : ['--proxy', 'http://127.0.0.1:$localPort'],
    url,
  ]);
  if (result.exitCode != 0) return null;
  final body = '${result.stdout}'.trim();
  return body.isEmpty ? 'empty' : body;
}

/// Leaves past the TUN's routes by naming the adapter, as a daemon may.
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

Future<String?> byAdapter(int index, {bool root = false}) async {
  final get = [python, '-c', getByAdapter, webTarget, '$index'];
  final result = root && !Platform.isWindows
      ? await Process.run('sudo', ['-n', ...get])
      : await Process.run(get.first, get.skip(1).toList());
  return result.exitCode == 0 ? '${result.stdout}'.trim() : null;
}

Future<bool> reaches(Object host, int port) async {
  try {
    final socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(seconds: 2),
    );
    socket.destroy();
    return true;
  } on SocketException {
    return false;
  }
}

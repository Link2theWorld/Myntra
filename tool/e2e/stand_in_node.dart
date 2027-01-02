import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:async/async.dart';

const standInUuid = '6f1a7c34-0a5e-4d0f-9f0c-2f5a3a5d1c77';
const standInLogin = ('me', 'secret');

typedef StandInTarget = ({String host, int port});

/// What a node of each kind is asked for, up to where the traffic begins.
/// Whoever asks without the user above is refused.
enum StandInKind {
  vless(_readVless),
  http(_readHttp),
  socks5(_readSocks5);

  const StandInKind(this.accept);

  final Future<StandInTarget> Function(
    ChunkedStreamReader<int> reader,
    Socket socket,
  )
  accept;

  /// A node of this kind, as a profile writes it.
  Map<String, Object> node(
    String name,
    int port, {
    bool udp = false,
    String? behind,
  }) => {
    ...{'name': name, 'type': this.name},
    ...{'server': '127.0.0.1', 'port': port, 'udp': udp},
    if (this == vless)
      'uuid': standInUuid
    else ...{
      'username': standInLogin.$1,
      'password': standInLogin.$2,
    },
    'dialer-proxy': ?behind,
  };
}

const _refused = SocketException('The stand-in does not know this user');

Future<Uint8List> _take(ChunkedStreamReader<int> reader, int count) async {
  final bytes = await reader.readBytes(count);
  if (bytes.length == count) return bytes;
  throw const SocketException('The Core hung up');
}

Future<String> readHttpHead(ChunkedStreamReader<int> reader) async {
  var head = '';
  while (!head.endsWith('\r\n\r\n')) {
    head += String.fromCharCode((await _take(reader, 1)).single);
  }
  return head;
}

Future<String> _takeText(ChunkedStreamReader<int> reader) async =>
    utf8.decode(await _take(reader, (await _take(reader, 1)).single));

Future<StandInTarget> _readTarget(
  ChunkedStreamReader<int> reader, {
  required int name,
  required bool portFirst,
}) async {
  Future<int> port() async =>
      ByteData.sublistView(await _take(reader, 2)).getUint16(0);
  final first = portFirst ? await port() : null;
  final kind = (await _take(reader, 1)).single;
  final host = switch (kind) {
    1 => InternetAddress.fromRawAddress(await _take(reader, 4)).address,
    _ when kind == name => await _takeText(reader),
    _ => InternetAddress.fromRawAddress(await _take(reader, 16)).address,
  };
  return (host: host, port: first ?? await port());
}

/// A version, the user and no addons, then a command, a port and an address.
Future<StandInTarget> _readVless(
  ChunkedStreamReader<int> reader,
  Socket socket,
) async {
  final head = await _take(reader, 19);
  final user = [
    for (final byte in head.skip(1).take(16))
      byte.toRadixString(16).padLeft(2, '0'),
  ].join();
  if (user != standInUuid.replaceAll('-', '') || head[18] != 1) throw _refused;
  final target = await _readTarget(reader, name: 2, portFirst: true);
  socket.add([0, 0]);
  return target;
}

Future<StandInTarget> _readHttp(
  ChunkedStreamReader<int> reader,
  Socket socket,
) async {
  final head = await readHttpHead(reader);
  final (username, password) = standInLogin;
  final login = base64.encode(utf8.encode('$username:$password'));
  if (!head.contains('Basic $login\r\n')) throw _refused;
  socket.write('HTTP/1.1 200 OK\r\n\r\n');
  final asked = Uri.parse('http://${head.split(' ')[1]}');
  return (host: asked.host, port: asked.port);
}

Future<StandInTarget> _readSocks5(
  ChunkedStreamReader<int> reader,
  Socket socket,
) async {
  await _take(reader, (await _take(reader, 2))[1]);
  socket.add([5, 2]);
  await _take(reader, 1);
  final login = (await _takeText(reader), await _takeText(reader));
  if (login != standInLogin) throw _refused;
  socket.add([1, 0]);
  await _take(reader, 3);
  final target = await _readTarget(reader, name: 3, portFirst: false);
  socket.add([5, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
  return target;
}

/// Hands the rest of a connection on to where it asks to go.
Future<void> passOn(
  ChunkedStreamReader<int> reader,
  Socket socket,
  StandInTarget target,
) async {
  final next = await Socket.connect(target.host, target.port);
  try {
    await Future.any([
      next.addStream(reader.readStream(1 << 40)),
      socket.addStream(next),
    ]);
  } finally {
    next.destroy();
  }
}

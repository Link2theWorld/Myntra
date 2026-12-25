import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'numbers.dart';
import 'probe.dart';
import 'verdict.dart';

/// An HTTP proxy on this machine that answers every request itself.
final class Node {
  Node._(this.name, this._server);

  static const bytes = 256 << 20;
  static final _chunk = Uint8List(1 << 20);

  static Future<Node> open(String name) async {
    final server = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      backlog: 1024,
    );
    final node = Node._(name, server);
    server.listen((socket) => unawaited(node._serve(socket)));
    return node;
  }

  final String name;
  final ServerSocket _server;
  final _sockets = <Socket>{};

  /// Every connection probe this server was asked to carry.
  final hops = <Hop>[];

  /// Takes connections and never answers, as a server behind a dead line does.
  bool silent = false;

  int get port => _server.port;

  String get entry =>
      '{name: $name, type: http, server: 127.0.0.1, port: $port}';

  Future<void> _serve(Socket socket) async {
    _sockets.add(socket);
    socket.done.ignore();
    try {
      var head = '';
      await for (final data in socket) {
        if (silent) continue;
        head += latin1.decode(data);
        final end = head.indexOf('\r\n\r\n');
        if (end == -1) continue;
        final line = head.split('\r\n').first;
        head = head.substring(end + 4);
        if (line.startsWith('CONNECT ')) {
          _note(line.split(' ')[1]);
          socket.write('HTTP/1.1 200 OK\r\n\r\n');
          continue;
        }
        if (line.contains('/bytes')) {
          socket.write('HTTP/1.1 200 OK\r\nContent-Length: $bytes\r\n\r\n');
          for (var sent = 0; sent < bytes; sent += _chunk.length) {
            socket.add(_chunk);
            await socket.flush();
          }
        } else {
          final body = 'via-$name';
          socket.write(
            'HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\n'
            'Connection: close\r\n\r\n$body',
          );
        }
        await socket.flush();
        await socket.close();
        return;
      }
    } on Object catch (_) {
      // The other end hung up, as it does whenever the Core is killed.
    } finally {
      _sockets.remove(socket);
      socket.destroy();
    }
  }

  void _note(String target) {
    final colon = target.lastIndexOf(':');
    final port = int.tryParse(target.substring(colon + 1));
    if (port == null) return;
    final probe = numbered(target.substring(0, colon), port);
    if (probe?.channel != Channel.tcp) return;
    hops.add(Hop(probe!.number, Clock.now, name));
  }

  Future<void> close() async {
    await _server.close();
    for (final socket in _sockets.toList()) {
      socket.destroy();
    }
  }
}

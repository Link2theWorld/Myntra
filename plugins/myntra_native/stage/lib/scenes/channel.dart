import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:myntra_native/myntra_native.dart';

import '../scene.dart';

final class ChannelScene extends Scene {
  ChannelScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'open': (_) => _open(),
    'coreStarted': (order) => _channel.coreStarted(pid: order['pid'] as int?),
    'heard': (_) => {'count': _count, 'bytes': _bytes, 'odd': _odd},
    'standStill': (order) =>
        sleep(Duration(milliseconds: order['milliseconds'] as int)),
    'watch': (_) => _watch(),
    'stalls': (_) => _stalls,
    'fill': (order) => _fill(order['bytes'] as int),
    'ping': (order) => _ping(order['count'] as int, order['text'] as String),
    'request': (order) => _request(order['text'] as String),
    'close': (_) => _close(),
  };

  late CoreChannel _channel;
  Completer<Uint8List>? _reply;
  int _count = 0;
  int _bytes = 0;

  /// Messages whose first eight bytes are not their place in the row.
  int _odd = 0;

  final _clock = Stopwatch();
  Duration _lastTurn = Duration.zero;
  bool _hasHeard = false;

  /// In microseconds, how long this thread was held up by each message.
  final List<int> _stalls = [];

  Future<Json> _open() async {
    final channel = _channel = await native.channels.open();
    _count = _bytes = _odd = 0;
    channel.messages.listen(_onMessage);
    unawaited(
      channel.connected.then(
        (pid) => report('channel.connected', {'pid': pid}),
        onError: (_) {},
      ),
    );
    unawaited(
      channel.closed.then(
        (failure) => report('channel.closed', {'why': failure?.code}),
      ),
    );
    return {
      'address': channel.address,
      'secret': channel.secret,
      'folders': [native.identity.dataDir, native.identity.cacheDir],
    };
  }

  void _onMessage(Uint8List message) {
    _hasHeard = true;
    final reply = _reply;
    if (reply != null) {
      _reply = null;
      reply.complete(message);
    } else {
      final place = ByteData.sublistView(message).getUint64(0, Endian.little);
      _odd += place == _count ? 0 : 1;
      _count++;
      _bytes += message.length;
    }
    _channel.consumed(message.length);
  }

  void _watch() {
    _lastTurn = _clock.elapsed;
    _hasHeard = false;
    _stalls.clear();
    if (!_clock.isRunning) {
      _clock.start();
      Timer.run(_turn);
    }
  }

  void _turn() {
    final now = _clock.elapsed;
    if (_hasHeard) {
      _hasHeard = false;
      _stalls.add((now - _lastTurn).inMicroseconds);
    }
    _lastTurn = now;
    Timer.run(_turn);
  }

  Json _fill(int bytes) {
    int accepted = 0;
    while (true) {
      final message = Uint8List(bytes);
      ByteData.sublistView(message).setUint64(0, accepted, Endian.little);
      final outcome = _channel.send(message);
      if (outcome != SendOutcome.accepted) {
        final urgent = _channel.send(Uint8List(8), urgent: true);
        return {
          'accepted': accepted,
          'then': outcome.name,
          'urgent': urgent.name,
        };
      }
      accepted++;
    }
  }

  Future<Uint8List> _answerTo(Uint8List message) {
    final reply = _reply = Completer<Uint8List>();
    _channel.send(message);
    return reply.future;
  }

  Future<Json> _ping(int count, String text) async {
    final message = utf8.encode(text);
    final taken = <int>[];
    for (int at = 0; at < count; at++) {
      final clock = Stopwatch()..start();
      await _answerTo(message);
      taken.add(clock.elapsedMicroseconds);
    }
    taken.sort();
    return {'half': taken[count ~/ 2], 'most': taken[count * 99 ~/ 100]};
  }

  Future<String> _request(String text) async =>
      utf8.decode(await _answerTo(utf8.encode(text)));

  Future<int> _close() async {
    final clock = Stopwatch()..start();
    await _channel.close();
    return clock.elapsedMicroseconds;
  }
}

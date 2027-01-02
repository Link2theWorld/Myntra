import 'dart:async';
import 'dart:typed_data';

import '../api/channel.dart';
import '../api/common.dart';
import 'part.dart';

final class FakeChannels extends FakePart implements CoreChannels {
  final List<FakeChannel> opened = [];

  @override
  Future<FakeChannel> open() => act('open', () {
    final channel = FakeChannel(opened.length + 1);
    opened.add(channel);
    return channel;
  });
}

final class FakeChannel extends FakePart implements CoreChannel {
  FakeChannel(int id) : address = 'fake-$id', secret = 'secret-$id' {
    _connected.future.ignore();
  }

  @override
  final String address;

  @override
  final String secret;

  final _connected = Completer<int?>();
  final _messages = StreamController<Uint8List>();
  final _closed = Completer<NativeFailure?>();
  bool _isClosed = false;

  /// What [send] took, in order.
  final List<Uint8List> sent = [];
  SendOutcome outcome = SendOutcome.accepted;
  int consumedBytes = 0;
  int? pid;

  @override
  void coreStarted({int? pid}) {
    calls.add('coreStarted $pid');
    this.pid = pid;
  }

  @override
  Future<int?> get connected => _connected.future;

  @override
  Stream<Uint8List> get messages => _messages.stream;

  @override
  void consumed(int bytes) => consumedBytes += bytes;

  @override
  Future<NativeFailure?> get closed => _closed.future;

  @override
  SendOutcome send(Uint8List message, {bool urgent = false}) {
    if (message.isEmpty) {
      throw ArgumentError.value(message, 'message', 'says nothing');
    }
    if (_isClosed || !_connected.isCompleted) {
      return SendOutcome.closed;
    }
    if (outcome == SendOutcome.accepted) {
      sent.add(message);
    }
    return outcome;
  }

  @override
  Future<void> close() => act('close', () => unawaited(hangUp()));

  /// As when the core passes every check.
  void connect([int? pid]) => _connected.complete(pid ?? this.pid);

  void receive(List<int> message) => _messages.add(Uint8List.fromList(message));

  /// As when the core hangs up, or with a [failure] when the line breaks.
  Future<void> hangUp([NativeFailure? failure]) async {
    if (_isClosed) {
      return;
    }
    _isClosed = true;
    if (!_connected.isCompleted) {
      _connected.completeError(
        failure ?? const NativeFailure(FailureKind.closed, 'channel.closed'),
      );
    }
    final delivered = _messages.close();
    if (_messages.hasListener) {
      await delivered;
    }
    _closed.complete(failure);
  }
}

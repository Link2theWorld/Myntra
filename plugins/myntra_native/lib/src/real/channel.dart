import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import '../api/channel.dart';
import '../api/common.dart';
import '../bridge/api/channel.dart' as wire;
import 'wire.dart';

/// The bridge copies byte by byte, which takes longer than asking for room from here
/// on.
const _large = 16 * 1024;

final class RealChannels implements CoreChannels {
  @override
  Future<CoreChannel> open() async => _RealChannel(await ask(wire.channelOpen));
}

final class _RealChannel implements CoreChannel {
  _RealChannel(wire.ChannelAddress address)
    : _id = address.id,
      address = address.address,
      secret = address.secret {
    _connected.future.ignore();
    _events = wire.channelEvents(id: _id).listen(_onEvent);
  }

  final int _id;
  final _connected = Completer<int?>();
  final _messages = StreamController<Uint8List>();
  final _closed = Completer<NativeFailure?>();
  late final StreamSubscription<wire.ChannelEvent> _events;

  @override
  final String address;

  @override
  final String secret;

  void _onEvent(wire.ChannelEvent event) {
    switch (event) {
      case wire.ChannelEvent(kind: wire.ChannelEventKind.connected)
          when !_connected.isCompleted:
        _connected.complete(event.pid);
      case wire.ChannelEvent(kind: wire.ChannelEventKind.message, :final body?):
        _messages.add(body);
      case wire.ChannelEvent(kind: wire.ChannelEventKind.closed):
        unawaited(_onClosed(event.failure?.opened));
      default:
    }
  }

  Future<void> _onClosed(NativeFailure? failure) async {
    if (!_connected.isCompleted) {
      _connected.completeError(
        failure ?? const NativeFailure(FailureKind.closed, 'channel.closed'),
      );
    }
    final delivered = _messages.close();
    if (_messages.hasListener) {
      await delivered;
    }
    if (!_closed.isCompleted) {
      _closed.complete(failure);
    }
    await _events.cancel();
  }

  @override
  void coreStarted({int? pid}) => wire.channelCoreStarted(id: _id, pid: pid);

  @override
  Future<int?> get connected => _connected.future;

  @override
  Stream<Uint8List> get messages => _messages.stream;

  @override
  void consumed(int bytes) => wire.channelConsumed(id: _id, bytes: bytes);

  @override
  Future<NativeFailure?> get closed => _closed.future;

  @override
  SendOutcome send(Uint8List message, {bool urgent = false}) =>
      SendOutcome.values.byName(_send(message, urgent).name);

  wire.SendOutcome _send(Uint8List message, bool urgent) {
    if (message.isEmpty) {
      throw ArgumentError.value(message, 'message', 'says nothing');
    }
    if (message.length < _large) {
      return wire.channelSend(id: _id, body: message, urgent: urgent);
    }
    final room = wire.channelRoom(id: _id, length: message.length);
    if (room.outcome != wire.SendOutcome.accepted) {
      return room.outcome;
    }
    Pointer<Uint8>.fromAddress(
      room.address,
    ).asTypedList(message.length).setAll(0, message);
    return wire.channelSendFilled(
      id: _id,
      address: room.address,
      length: message.length,
      urgent: urgent,
    );
  }

  @override
  Future<void> close() => ask(() => wire.channelClose(id: _id));
}

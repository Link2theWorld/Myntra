import 'dart:async';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/src/bridge/api/channel.dart' as wire;
import 'package:myntra_native/src/bridge/api/common.dart' as wire;
import 'package:myntra_native/src/real/channel.dart';
import 'package:myntra_native/testing.dart';

import 'contract/channel.dart';
import 'support.dart';

void main() {
  final system = _Wire()..install();

  group('fake', () => channelContract(_FakeRig.new));
  group('real', () => channelContract(() => _RealRig(system)));

  test('no room for a large message says what stood in the way', () async {
    final channel = await _RealRig(system).channels.open();
    system.refusal = wire.SendOutcome.busy;
    expect(channel.send(Uint8List(20000)), SendOutcome.busy);
    expect(system.sent, isEmpty);
  });
}

final class _FakeRig implements ChannelRig {
  @override
  final FakeChannels channels = FakeChannels();

  FakeChannel get _channel => channels.opened.last;

  @override
  void connect(int pid) => _channel.connect(pid);

  @override
  void receive(List<int> message) => _channel.receive(message);

  @override
  void hangUp([String? failure]) => unawaited(
    _channel.hangUp(
      failure == null ? null : NativeFailure(FailureKind.other, failure),
    ),
  );

  @override
  List<List<int>> get sent => _channel.sent;
}

final class _RealRig implements ChannelRig {
  _RealRig(this._system) {
    _system.reset();
  }

  final _Wire _system;

  @override
  final CoreChannels channels = RealChannels();

  @override
  void connect(int pid) =>
      _system.tell(wire.ChannelEventKind.connected, pid: pid);

  @override
  void receive(List<int> message) => _system.tell(
    wire.ChannelEventKind.message,
    body: Uint8List.fromList(message),
  );

  @override
  void hangUp([String? failure]) => _system.tell(
    wire.ChannelEventKind.closed,
    failure: failure == null
        ? null
        : wire.Failure(kind: wire.FailureKind.other, code: failure, detail: ''),
  );

  @override
  List<List<int>> get sent => _system.sent;
}

final class _Wire extends PlayedWire {
  late StreamController<wire.ChannelEvent> _events;
  final List<List<int>> sent = [];
  wire.SendOutcome? refusal;
  bool _hasCore = false;

  void reset() {
    sent.clear();
    refusal = null;
  }

  wire.SendOutcome _take(List<int> body) {
    if (!_hasCore) {
      return wire.SendOutcome.closed;
    }
    sent.add(body);
    return wire.SendOutcome.accepted;
  }

  void tell(
    wire.ChannelEventKind kind, {
    int? pid,
    Uint8List? body,
    wire.Failure? failure,
  }) {
    _hasCore = kind != wire.ChannelEventKind.closed;
    _events.add(
      wire.ChannelEvent(
        kind: kind,
        connection: 1,
        pid: pid,
        body: body,
        failure: failure,
      ),
    );
  }

  @override
  Future<wire.ChannelAddress> crateApiChannelChannelOpen() async {
    _events = StreamController();
    _hasCore = false;
    return const wire.ChannelAddress(
      id: 1,
      address: '/tmp/line',
      secret: 'secret',
    );
  }

  @override
  Future<void> crateApiChannelChannelClose({required int id}) async {
    if (!_events.isClosed) {
      tell(wire.ChannelEventKind.closed);
      unawaited(_events.close());
    }
  }

  @override
  Stream<wire.ChannelEvent> crateApiChannelChannelEvents({required int id}) =>
      _events.stream;

  @override
  wire.SendOutcome crateApiChannelChannelSend({
    required int id,
    required List<int> body,
    required bool urgent,
  }) => _take(body);

  @override
  wire.SendRoom crateApiChannelChannelRoom({
    required int id,
    required int length,
  }) {
    final refusal = this.refusal;
    return refusal == null
        ? wire.SendRoom(
            outcome: wire.SendOutcome.accepted,
            address: malloc<Uint8>(length).address,
          )
        : wire.SendRoom(outcome: refusal, address: 0);
  }

  @override
  wire.SendOutcome crateApiChannelChannelSendFilled({
    required int id,
    required int address,
    required int length,
    required bool urgent,
  }) {
    final room = Pointer<Uint8>.fromAddress(address);
    final outcome = _take(Uint8List.fromList(room.asTypedList(length)));
    malloc.free(room);
    return outcome;
  }
}

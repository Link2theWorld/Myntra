import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import '../support.dart';

abstract class ChannelRig {
  CoreChannels get channels;
  void connect(int pid);
  void receive(List<int> message);
  void hangUp([String? failure]);
  List<List<int>> get sent;
}

void channelContract(ChannelRig Function() make) {
  late ChannelRig rig;

  setUp(() => rig = make());

  test('messages wait for a listener and all come before the end', () async {
    final channel = await rig.channels.open();
    expect(channel.address, isNotEmpty);
    expect(channel.secret, isNotEmpty);
    rig.connect(42);
    expect(await channel.connected, 42);
    rig
      ..receive([1])
      ..receive([2, 3]);
    await settle();
    final order = <Object?>[];
    channel.messages.listen((message) => order.add([...message]));
    final closed = channel.closed.then((_) => order.add('closed'));
    rig
      ..receive([4])
      ..hangUp();
    await closed;
    expect(order, [
      [1],
      [2, 3],
      [4],
      'closed',
    ]);
  });

  test('nothing is taken without a core', () async {
    final channel = await rig.channels.open();
    final message = Uint8List(1);
    expect(channel.send(message), SendOutcome.closed);
    rig.connect(1);
    await channel.connected;
    expect(channel.send(message), SendOutcome.accepted);
    rig.hangUp();
    await channel.closed;
    expect(channel.send(message), SendOutcome.closed);
    expect(rig.sent, hasLength(1));
  });

  test('an empty message is a mistake', () async {
    final channel = await rig.channels.open();
    expect(() => channel.send(Uint8List(0)), throwsArgumentError);
  });

  test('closing ends the messages, and is no failure', () async {
    for (final isConnected in [false, true]) {
      final channel = await rig.channels.open();
      if (isConnected) {
        rig.connect(1);
      }
      final ended = channel.messages.toList();
      await channel.close();
      await channel.close();
      expect(await ended, isEmpty);
      expect(await channel.closed, isNull);
    }
  });

  /// Taking the listener away first used to hang the close.
  test('closing after listening no more does not hang', () async {
    final channel = await rig.channels.open();
    rig.connect(1);
    await channel.messages.listen((_) {}).cancel();
    await channel.close();
    expect(await channel.closed, isNull);
  });

  test('a message of any size arrives as it was', () async {
    final channel = await rig.channels.open();
    rig.connect(1);
    await channel.connected;
    for (final length in [1, 16 * 1024 - 1, 16 * 1024, 300000]) {
      final message = Uint8List.fromList([
        for (int at = 0; at < length; at++) at % 251,
      ]);
      expect(channel.send(message), SendOutcome.accepted);
      expect(rig.sent.last, message);
    }
  });

  test('a line that breaks says why', () async {
    final channel = await rig.channels.open();
    rig.hangUp('channel.broken');
    await expectLater(channel.connected, failsWith('channel.broken'));
    expect((await channel.closed)?.code, 'channel.broken');
  });

  test('the other side hanging up is no failure', () async {
    final channel = await rig.channels.open();
    rig
      ..connect(1)
      ..hangUp();
    expect(await channel.closed, isNull);
  });
}

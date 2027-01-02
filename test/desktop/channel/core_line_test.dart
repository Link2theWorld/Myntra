import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fl_clash/desktop/channel/core_line.dart';
import 'package:fl_clash/desktop/channel/message_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

import 'support.dart';

void main() {
  late FakeChannels channels;
  late FakeChannel channel;
  late CoreLine line;

  setUp(() async {
    channels = FakeChannels();
    line = await CoreLine.open(channels);
    channel = channels.opened.single;
    addTearDown(line.close);
  });

  Uint8List bytesOf(Object? message) => utf8.encode(json.encode(message));

  CoreMessage long(int id) => {'id': id, 'text': '文' * readElsewhereFrom};

  Future<List<Object?>> untilTheEnd() async {
    final heard = <Object?>[];
    line.messages.listen((message) => heard.add(message['id']));
    unawaited(channel.hangUp());
    await line.closed;
    return [...heard, 'closed'];
  }

  test('it is the channel that is opened and connected', () async {
    expect((line.address, line.secret), (channel.address, channel.secret));
    line.coreStarted(pid: 7);
    channel.connect();
    expect(await line.connected, 7);
  });

  test('short and long messages come in order, and the end last', () async {
    channel.connect(1);
    for (final message in [
      {'id': 1},
      long(2),
      {'id': 3},
      {'id': 4},
      long(5),
      {'id': 6},
    ]) {
      channel.receive(bytesOf(message));
    }
    expect(await untilTheEnd(), [1, 2, 3, 4, 5, 6, 'closed']);
  });

  test('a short message on its own is there without waiting', () async {
    final heard = <CoreMessage>[];
    line.messages.listen(heard.add);
    channel.receive(
      bytesOf({
        'id': 1,
        'result': {'名字': '示例'},
      }),
    );
    await pumpEventQueue();
    expect(heard, [
      {
        'id': 1,
        'result': {'名字': '示例'},
      },
    ]);
  });

  test('the core is told of what was taken, and only then', () async {
    final bytes = bytesOf({'id': 1});
    channel
      ..receive(bytes)
      ..receive(bytes);
    await pumpEventQueue();
    expect(channel.consumedBytes, 0);

    final subscription = line.messages.listen((_) {});
    await pumpEventQueue();
    expect(channel.consumedBytes, 2 * bytes.length);

    subscription.pause();
    channel.receive(bytes);
    await pumpEventQueue();
    expect(channel.consumedBytes, 2 * bytes.length);
    subscription.resume();
    await pumpEventQueue();
    expect(channel.consumedBytes, 3 * bytes.length);

    await subscription.cancel();
    channel.receive(bytes);
    await pumpEventQueue();
    expect(channel.consumedBytes, 4 * bytes.length);
  });

  /// The two used to hang in one of the two orders.
  test('closing and listening no more go in any order', () async {
    final first = line.messages.listen((_) {});
    await first.cancel();
    await line.close();
    expect(await line.closed, isNull);

    final other = await CoreLine.open(channels);
    final second = other.messages.listen((_) {});
    await other.close();
    await second.cancel();
    expect(await other.closed, isNull);

    final unheard = await CoreLine.open(channels);
    await unheard.close();
    await unheard.close();
    expect(await unheard.closed, isNull);
  });

  test('closing does not wait for a long message', () async {
    final heard = <CoreMessage>[];
    line.messages.listen(heard.add);
    channel
      ..receive(connections(50000))
      ..receive(bytesOf({'id': 2}));
    await pumpEventQueue();
    await line.close();
    expect(await line.closed, isNull);
    expect(heard, isEmpty);
    expect(channel.calls.last, 'close');
  });

  test('a listener can close the line from within a message', () async {
    final heard = <Object?>[];
    line.messages.listen((message) {
      heard.add(message['id']);
      unawaited(line.close());
    });
    channel
      ..receive(bytesOf(long(1)))
      ..receive(bytesOf({'id': 2}));
    await line.closed;
    expect(heard, [1]);
  });

  test('why the line broke is passed on', () async {
    const broken = NativeFailure(FailureKind.other, 'channel.broken');
    await channel.hangUp(broken);
    expect(await line.closed, broken);
    await expectLater(
      line.connected,
      throwsA(
        isA<NativeFailure>().having((it) => it.code, 'code', 'channel.broken'),
      ),
    );
  });

  for (final (name, bytes) in [
    ('not JSON', utf8.encode('{')),
    ('no object', utf8.encode('[1]')),
    ('not text', [0xff, 0xfe]),
    ('long and not JSON', List.filled(readElsewhereFrom, 0x20)),
  ]) {
    test('$name ends the line', () async {
      final heard = <Object?>[];
      line.messages.listen((message) => heard.add(message['id']));
      channel
        ..receive(bytesOf({'id': 1}))
        ..receive(bytes)
        ..receive(bytesOf({'id': 2}));
      expect((await line.closed)?.code, 'channel.garbled');
      expect(heard, [1]);
      expect(channel.calls, contains('close'));
    });
  }

  test('a message goes out as JSON, no longer than the core takes', () {
    channel.connect(1);
    const message = {'method': 'config.apply', 'params': '文'};
    expect(line.send(message), SendOutcome.accepted);
    expect(json.decode(utf8.decode(channel.sent.single)), message);

    line.longestMessage = 20;
    expect(line.send(message), SendOutcome.tooLarge);
    channel.outcome = SendOutcome.busy;
    expect(line.send({'id': 1}, urgent: true), SendOutcome.busy);
  });
}

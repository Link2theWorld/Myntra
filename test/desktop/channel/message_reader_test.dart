import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/desktop/channel/message_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  final reader = MessageReader();
  tearDownAll(reader.close);

  test('reads the same as on this thread', () async {
    final bytes = connections(300);
    expect(await reader.read(bytes), json.decode(utf8.decode(bytes)));
  });

  test('says when it cannot be read, and goes on', () async {
    for (final wrong in ['{', '[1]', '"text"']) {
      await expectLater(
        reader.read(utf8.encode(wrong)),
        throwsA(isA<FormatException>()),
      );
    }
    expect(await reader.read(utf8.encode('{"id":1}')), {'id': 1});
  });

  test('closing ends what is being read', () async {
    final other = MessageReader();
    final reading = other.read(connections(50000));
    final ended = expectLater(reading, throwsA(isA<ReaderClosed>()));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    other.close();
    await ended;
    await expectLater(other.read(connections(1)), throwsA(isA<ReaderClosed>()));
  });

  test(
    'the interface goes on while ten thousand connections are read',
    () async {
      final bytes = connections(10000);
      final here = Stopwatch()..start();
      readMessage(bytes);
      here.stop();

      await reader.read(connections(1));
      final clock = Stopwatch()..start();
      Duration last = Duration.zero;
      Duration longest = Duration.zero;
      int turns = 0;
      final ticking = Timer.periodic(const Duration(milliseconds: 1), (_) {
        final now = clock.elapsed;
        longest = now - last > longest ? now - last : longest;
        last = now;
        turns++;
      });
      await reader.read(bytes);
      ticking.cancel();
      printOnFailure('$turns turns');
      // ignore: avoid_print
      print(
        '${bytes.length} bytes: here ${here.elapsedMicroseconds} us, elsewhere '
        '${clock.elapsedMicroseconds} us with at most '
        '${longest.inMicroseconds} us between two turns of this thread',
      );
      expect(turns, greaterThan(2));
    },
  );
}

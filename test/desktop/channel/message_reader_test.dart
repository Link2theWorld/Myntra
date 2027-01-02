import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/desktop/channel/message_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  test('reads the same as on this thread', () async {
    final bytes = connections(300);
    expect(await readMessageElsewhere(bytes), json.decode(utf8.decode(bytes)));
  });

  test('says when it cannot be read', () async {
    for (final wrong in ['{', '[1]', '"text"']) {
      await expectLater(
        readMessageElsewhere(utf8.encode(wrong)),
        throwsA(isA<FormatException>()),
      );
    }
  });

  test(
    'the interface goes on while ten thousand connections are read',
    () async {
      final bytes = connections(10000);
      final here = Stopwatch()..start();
      readMessage(bytes);
      here.stop();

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
      await readMessageElsewhere(bytes);
      ticking.cancel();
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

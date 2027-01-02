import 'dart:async';

import 'package:fl_clash/desktop/network/reconnector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<DateTime> tries;
  late DateTime Function() now;
  late FutureOr<bool> Function() connect;
  late Reconnector reconnector;

  setUp(() {
    tries = [];
    connect = () => false;
    reconnector = Reconnector(() async {
      tries.add(now());
      return connect();
    });
  });

  Future<void> pass(WidgetTester tester, int seconds) async {
    for (int step = 0; step < seconds * 10; step++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  List<int> pauses() => [
    for (int at = 1; at < tries.length; at++)
      tries[at].difference(tries[at - 1]).inSeconds,
  ];

  void check(String name, Future<void> Function(WidgetTester tester) body) =>
      testWidgets(name, (tester) async {
        now = tester.binding.clock.now;
        await body(tester);
        reconnector.dispose();
      });

  check('it tries at once, and after 1, 4 and 10 seconds', (tester) async {
    reconnector.broke();
    expect(reconnector.value, ReconnectState.waiting);
    await pass(tester, 120);
    expect(pauses(), [1, 4, 10]);
    expect(reconnector.value, ReconnectState.givenUp);
  });

  check('having given up, it starts over when the network is back', (
    tester,
  ) async {
    reconnector.broke();
    await pass(tester, 60);
    tries.clear();
    connect = () => true;
    reconnector.networkIsBack();
    await pass(tester, 5);
    expect(tries, hasLength(1));
    expect(reconnector.value, ReconnectState.idle);
  });

  check('it does not wait for the next try when the network is back', (
    tester,
  ) async {
    reconnector.broke();
    await pass(tester, 7);
    expect(tries, hasLength(3));
    final back = now();
    connect = () => true;
    reconnector.networkIsBack();
    await pass(tester, 1);
    expect(tries, hasLength(4));
    expect(tries.last.difference(back), lessThan(const Duration(seconds: 1)));
  });

  check('a network that is back during a try gives four more', (tester) async {
    final answers = <Completer<bool>>[];
    connect = () {
      answers.add(Completer());
      return answers.last.future;
    };
    reconnector.broke();
    await pass(tester, 1);
    expect(reconnector.value, ReconnectState.trying);
    reconnector.networkIsBack();
    await pass(tester, 1);
    expect(tries, hasLength(1));
    connect = () => false;
    answers.single.complete(false);
    await pass(tester, 60);
    expect(tries, hasLength(5));
    expect(pauses().skip(1), [1, 4, 10]);
  });

  check('another network does not touch a Core that runs', (tester) async {
    reconnector.networkIsBack();
    await pass(tester, 5);
    expect(tries, isEmpty);
    expect(reconnector.value, ReconnectState.idle);
  });

  check('a user who disconnects is left alone', (tester) async {
    reconnector.broke();
    await pass(tester, 2);
    reconnector.stop();
    tries.clear();
    reconnector.networkIsBack();
    await pass(tester, 60);
    expect(tries, isEmpty);
    expect(reconnector.value, ReconnectState.idle);
  });

  check('a try that the user has overtaken changes nothing', (tester) async {
    final answer = Completer<bool>();
    connect = () => answer.future;
    reconnector.broke();
    await pass(tester, 1);
    reconnector.stop();
    answer.complete(false);
    await pass(tester, 60);
    expect(tries, hasLength(1));
    expect(reconnector.value, ReconnectState.idle);
  });

  check('only after a minute is the next end a new one', (tester) async {
    connect = () => true;
    reconnector.broke();
    await pass(tester, 30);
    connect = () => false;
    tries.clear();
    reconnector.broke();
    await pass(tester, 60);
    expect(pauses(), [4, 10], reason: 'one try was used up half a minute ago');

    reconnector.stop();
    connect = () => true;
    reconnector.broke();
    await pass(tester, 61);
    connect = () => false;
    tries.clear();
    reconnector.broke();
    await pass(tester, 60);
    expect(pauses(), [1, 4, 10]);
  });

  check('a try that throws has failed', (tester) async {
    connect = () => throw const FormatException();
    reconnector.broke();
    await pass(tester, 60);
    expect(tries, hasLength(4));
  });
}

import 'dart:async';

import 'package:fl_clash/common/proxy.dart';
import 'package:fl_clash/models/models.dart' show ProxyState;
import 'package:flutter_test/flutter_test.dart';

class _FakeProxy implements SystemProxy {
  final List<String> calls = [];
  Future<bool>? held;
  Error? failure;

  Future<bool> _call(String name) async {
    calls.add(name);
    final error = failure;
    failure = null;
    if (error != null) {
      throw error;
    }
    final result = held ?? Future.value(true);
    held = null;
    return result;
  }

  @override
  Future<bool> start(int port, List<String> bypassDomain, String? pacScript) {
    return _call(pacScript == null ? 'start $port' : 'pac $port');
  }

  @override
  Future<bool> stop() => _call('stop');

  SystemProxyHold holding = SystemProxyHold.kept;

  @override
  Future<SystemProxyHold> hold() async => holding;
}

ProxyState _state({
  required bool isStart,
  bool held = false,
  bool systemProxy = true,
  String? pacScript,
}) {
  return ProxyState(
    isStart: isStart,
    held: held,
    systemProxy: systemProxy,
    bassDomain: const [],
    port: 7890,
    pacScript: pacScript,
  );
}

void main() {
  test('applies changes in the order they come', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    unawaited(queue.apply(_state(isStart: true)));
    await queue.apply(_state(isStart: false));

    expect(proxy.calls, ['start 7890', 'stop']);
  });

  test('close stops last and drops the starts queued before it', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);
    final inFlight = Completer<bool>();
    proxy.held = inFlight.future;

    unawaited(queue.apply(_state(isStart: true)));
    await pumpEventQueue();
    unawaited(queue.apply(_state(isStart: true)));
    final closed = queue.close();
    await pumpEventQueue();
    expect(proxy.calls, ['start 7890']);

    inFlight.complete(true);
    await closed;
    await queue.apply(_state(isStart: true));

    expect(proxy.calls, ['start 7890', 'stop']);
  });

  test('a failing call does not stall the queue', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);
    proxy.failure = StateError('channel gone');

    await queue.apply(_state(isStart: true));
    await queue.apply(_state(isStart: false));

    expect(proxy.calls, ['start 7890', 'stop']);
  });

  test('a held run keeps the proxy, and only its end stops it', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    expect(await queue.apply(_state(isStart: true, held: true)), isTrue);
    expect(await queue.apply(_state(isStart: false, held: true)), isTrue);
    expect(proxy.calls, ['start 7890']);
    await queue.apply(_state(isStart: true, held: true));
    await queue.apply(_state(isStart: false, held: true));
    await queue.apply(_state(isStart: false));

    expect(proxy.calls, ['start 7890', 'start 7890', 'stop']);
  });

  test('turning the system proxy off ends it even for a held run', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    await queue.apply(_state(isStart: true, held: true));
    await queue.apply(_state(isStart: false, held: true, systemProxy: false));

    expect(proxy.calls, ['start 7890', 'stop']);
  });

  test('a run held over from an app that is gone is put behind the closed '
      'port at once, and a stop undoes it', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    expect(await queue.apply(_state(isStart: false, held: true)), isTrue);
    await queue.apply(_state(isStart: false));

    expect(proxy.calls, ['start 7890', 'stop']);
  });

  test('a PAC script, which may fall back on DIRECT, gives way to the plain '
      'proxy while the run is down or the app restarts', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    await queue.apply(_state(isStart: true, held: true, pacScript: 'x'));
    await queue.apply(_state(isStart: false, held: true, pacScript: 'x'));
    await queue.apply(_state(isStart: true, held: true, pacScript: 'x'));
    await queue.close(keep: true);

    expect(proxy.calls, ['pac 7890', 'start 7890', 'pac 7890', 'start 7890']);
  });

  test('an app that hands its run over leaves the proxy on', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    await queue.apply(_state(isStart: true, held: true));
    await queue.close(keep: true);
    await queue.apply(_state(isStart: false));

    expect(proxy.calls, ['start 7890']);
  });

  test('says when the system did not take the proxy', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    proxy.held = Future.value(false);
    expect(await queue.apply(_state(isStart: true)), isFalse);
    proxy.failure = StateError('channel gone');
    expect(await queue.apply(_state(isStart: true)), isFalse);
    expect(await queue.apply(_state(isStart: true)), isTrue);
    expect(await queue.apply(_state(isStart: false)), isNull);
  });

  test('a run that is lost has no more of a proxy than it had', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    proxy.held = Future.value(false);
    await queue.apply(_state(isStart: true, held: true));
    expect(await queue.apply(_state(isStart: false, held: true)), isFalse);
  });

  group('a recheck', () {
    late _FakeProxy proxy;
    late SystemProxyQueue queue;
    late DateTime now;

    setUp(() {
      proxy = _FakeProxy();
      now = DateTime(2027);
      queue = SystemProxyQueue(proxy, now: () => now);
    });

    test('sets what another program took away, but no more than once a '
        'minute', () async {
      await queue.apply(_state(isStart: true, pacScript: 'x'));
      proxy.calls.clear();
      proxy.holding = SystemProxyHold.lost;
      expect(await queue.recheck(), isTrue);
      expect(proxy.calls, ['pac 7890']);

      now = now.add(const Duration(seconds: 59));
      expect(await queue.recheck(), isFalse);
      expect(proxy.calls, ['pac 7890']);
      expect(await queue.restore(), isTrue);
      expect(proxy.calls, ['pac 7890', 'pac 7890']);

      now = now.add(const Duration(seconds: 1));
      await queue.recheck();
      expect(proxy.calls, hasLength(3));
    });

    test('clears a failure once the system has the proxy after all', () async {
      proxy.held = Future.value(false);
      expect(await queue.apply(_state(isStart: true)), isFalse);
      expect(await queue.recheck(), isTrue);
      expect(proxy.calls, ['start 7890']);
    });

    test('sets each network that joins, and nothing while offline', () async {
      await queue.apply(_state(isStart: true));
      proxy.holding = SystemProxyHold.joined;
      await queue.recheck();
      await queue.recheck();
      expect(proxy.calls, hasLength(3));

      proxy.holding = SystemProxyHold.unknown;
      expect(await queue.recheck(), isTrue);
      expect(proxy.calls, hasLength(3));
    });

    test('touches nothing without a proxy of its own', () async {
      proxy.holding = SystemProxyHold.lost;
      expect(await queue.recheck(), isNull);
      await queue.apply(_state(isStart: true));
      await queue.apply(_state(isStart: false));
      proxy.calls.clear();
      expect(await queue.recheck(), isNull);
      expect(await queue.restore(), isNull);
      expect(proxy.calls, isEmpty);
    });
  });

  test('leaves a proxy it never set alone', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    await queue.apply(_state(isStart: false));
    await queue.close();

    expect(proxy.calls, isEmpty);
  });

  test('tries a failed stop again on close', () async {
    final proxy = _FakeProxy();
    final queue = SystemProxyQueue(proxy);

    await queue.apply(_state(isStart: true));
    proxy.held = Future.value(false);
    await queue.apply(_state(isStart: false));
    await queue.close();
    await queue.close();

    expect(proxy.calls, ['start 7890', 'stop', 'stop']);
  });

  test('the copied proxy env sets all_proxy in the shell it targets', () {
    expect(
      proxyEnvCommand(7890, isWindows: true),
      r'$env:all_proxy="http://127.0.0.1:7890"',
    );
    expect(
      proxyEnvCommand(7890, isWindows: false),
      'export all_proxy=http://127.0.0.1:7890',
    );
  });
}

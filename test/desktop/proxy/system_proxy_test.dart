import 'dart:math';

import 'package:fl_clash/desktop/proxy/system_proxy.dart';
import 'package:fl_clash/desktop/proxy/trouble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

const _list = ['localhost'];

void main() {
  late _World world;

  setUp(() => world = _World());

  test('the port is open first, and closed last', () async {
    await world.wish();
    expect(world.done, ['open 7890', 'take over 7890']);
    expect(world.proxy.value.state, ProxyState.on);
    expect(world.proxy.needsPort, isTrue);
    world.done.clear();
    await world.wish(isOn: false);
    expect(world.done, ['restore', 'close 7890']);
    expect(world.proxy.value.state, ProxyState.off);
    expect(world.proxy.needsPort, isFalse);
  });

  test('a port that the user has opened stays open', () async {
    await world.wish(isOn: false, isPortOpen: true);
    expect(world.done, ['open 7890']);
    await world.wish(isPortOpen: true);
    await world.wish(isOn: false, isPortOpen: true);
    expect(world.done, ['open 7890', 'take over 7890', 'restore']);
    await world.wish(isOn: false);
    expect(world.done.last, 'close 7890');
  });

  test('another port is open before the old one goes', () async {
    await world.wish();
    world.done.clear();
    await world.wish(port: 7891);
    expect(world.done, ['open 7891', 'take over 7891', 'close 7890']);
  });

  test('it waits for the connection', () async {
    await world.wish(link: .off);
    await world.wish(link: .starting);
    expect(world.done, isEmpty);
    await world.wish();
    expect(world.done, ['open 7890', 'take over 7890']);
  });

  test('a Core that breaks off leaves the system blocked', () async {
    await world.wish();
    world.done.clear();
    for (final link in [
      LinkState.starting,
      LinkState.broken,
      LinkState.starting,
    ]) {
      await world.wish(link: link);
      expect(world.proxy.value.state, ProxyState.blocking);
      expect(world.proxy.needsPort, isTrue);
    }
    expect(world.done, isEmpty);
    await world.wish();
    expect(world.done, ['open 7890'], reason: 'the system still leads there');
    expect(world.proxy.value.state, ProxyState.on);
  });

  test('the user can always disconnect', () async {
    for (final link in [LinkState.off, LinkState.paused]) {
      world = _World();
      await world.wish();
      await world.wish(link: .broken);
      await world.wish(link: link);
      expect(world.done.last, 'restore');
      expect(world.proxy.value.state, ProxyState.off);
    }
  });

  test('cut off while connected, it stays blocked and connects', () async {
    world.control.hold = .held;
    expect(await world.proxy.start(mixedPort: 7890), isTrue);
    expect(world.proxy.value.state, ProxyState.blocking);
    expect(world.proxy.value.isResuming, isTrue);
    await world.wish(link: .starting);
    expect(world.proxy.value.isResuming, isTrue);
    await world.wish();
    expect(world.proxy.value.state, ProxyState.on);
    expect(world.proxy.value.isResuming, isFalse);
  });

  test('cut off while connected, only the user has it put back', () async {
    final ways = <Future<void> Function()>[
      () => world.proxy.disconnect(),
      () async {
        await world.wish(link: .off);
        await world.proxy.disconnect();
      },
      () => world.wish(isOn: false, link: .off),
      () => world.wish(isOn: false, link: .starting),
      () async {
        await world.wish(link: .starting);
        await world.wish(link: .off);
      },
      () => world.proxy.leave(),
    ];
    for (final (index, disconnect) in ways.indexed) {
      for (final isKnown in [true, false]) {
        world = _World()..control.hold = .held;
        if (!isKnown) {
          world.failures = 2;
        }
        expect(await world.proxy.start(mixedPort: 7890), isKnown);
        await world.wish(link: .off);
        expect(world.done, isEmpty, reason: 'nobody has decided yet');
        expect(world.proxy.value.state, ProxyState.blocking);
        expect(world.proxy.value.isResuming, isKnown);
        expect(world.proxy.value.trouble, isKnown ? isNull : isNotNull);
        await disconnect();
        expect(world.done, ['restore'], reason: 'way $index');
        expect(world.proxy.value.state, ProxyState.off);
      }
    }
  });

  test('looking back is tried twice before the user has to decide', () async {
    for (final hold in [ProxyHold.held, ProxyHold.notHeld]) {
      world = _World()
        ..control.hold = hold
        ..failures = 1;
      final isHeld = hold == .held;
      expect(await world.proxy.start(mixedPort: 7890), isHeld);
      expect(world.proxy.value.trouble, isNull);
      expect(world.proxy.needsPort, isHeld);
    }
  });

  test('a port that cannot be changed leaves the system as it was', () async {
    await world.wish();
    world.control.failNext();
    await world.wish(port: 7891);
    expect(world.proxy.value.state, ProxyState.on);
    expect(world.proxy.value.trouble, isNotNull);
    expect(world.done, ['open 7890', 'take over 7890', 'open 7891']);
    expect(world.ports.opened, {7890, 7891}, reason: 'it may lead to either');

    // Even back to the last one, which may be half gone.
    await world.wish();
    expect(world.done.last, 'close 7891');
    expect(world.done.where((step) => step == 'take over 7890'), hasLength(2));
  });

  test('without a trace of the last time nothing happens', () async {
    expect(await world.proxy.start(mixedPort: 7890), isFalse);
    await world.wish(link: .off);
    await world.proxy.leave();
    expect(world.done, isEmpty);
  });

  test('a failure says why, and is made good by trying again', () async {
    const failure = NativeFailure(
      .needsAdmin,
      'proxy.networksetup',
      osCode: 14,
    );
    world.control.failNext(failure);
    await world.wish();
    expect(world.proxy.value.state, ProxyState.off);
    expect(world.proxy.value.trouble, (
      kind: TroubleKind.needsAdmin,
      osCode: 14,
    ));
    world.proxy.retry();
    await world.proxy.settled;
    expect(world.proxy.value.state, ProxyState.on);
    expect(world.proxy.value.trouble, isNull);
  });

  test('what failed halfway is put back all the same', () async {
    world.control.failNext(const NativeFailure(.timedOut, 'proxy.timed-out'));
    await world.wish();
    await world.wish(link: .off);
    expect(world.done.last, 'restore');
  });

  test('a restore that failed is tried again on the way out', () async {
    await world.wish();
    world.control.failNext(const NativeFailure(.timedOut, 'proxy.timed-out'));
    await world.wish(isOn: false);
    expect(world.proxy.value.trouble?.kind, TroubleKind.timedOut);
    expect(world.done, isNot(contains('close 7890')));
    world.done.clear();
    await world.proxy.leave();
    expect(world.done, ['restore']);
  });

  test('without the port the system is left alone', () async {
    world.ports.isRefusing = true;
    await world.wish();
    expect(world.done, isEmpty);
    expect(world.proxy.value.trouble?.kind, TroubleKind.portClosed);
  });

  test('what was left out is told', () async {
    const skip = (place: 'VPN', reason: FailureKind.denied, osCode: 5);
    world.control.skips = [skip];
    await world.wish();
    expect(world.proxy.value.skipped, [skip]);
  });

  test('a change by somebody else is told, and undone when asked to', () async {
    await world.wish();
    world.control.notify(.changedByOthers);
    await pumpEventQueue();
    expect(world.proxy.value.isChangedByOthers, isTrue);
    await world.wish(link: .starting);
    await world.wish();
    expect(world.done.where((step) => step.startsWith('take')), hasLength(1));
    world.proxy.retry();
    await world.proxy.settled;
    expect(world.proxy.value.isChangedByOthers, isFalse);
    expect(world.done.where((step) => step.startsWith('take')), hasLength(2));
  });

  test('on the way out it is put back after what is under way', () async {
    world.control.delay = const Duration(milliseconds: 5);
    world.proxy.update(_wish());
    await pumpEventQueue();
    await world.proxy.leave();
    await world.proxy.settled;
    expect(world.control.hold, ProxyHold.notHeld);
    await world.wish(port: 7891);
    expect(world.control.calls.last, 'restore');
  });

  test('an update leaves it to the next version', () async {
    await world.wish();
    await world.proxy.leave(forUpdate: true);
    expect(world.control.hold, ProxyHold.held);
    expect(world.done, isNot(contains('restore')));
    expect(world.inspections, 1, reason: 'the watcher knows by then');
  });

  test('who stays after all goes on', () async {
    await world.wish();
    await world.proxy.leave();
    world.proxy.stay();
    await world.proxy.settled;
    expect(world.proxy.value.state, ProxyState.on);
  });

  test('of two hundred things in a row the last one counts', () async {
    for (int seed = 0; seed < 30; seed++) {
      final dice = Random(seed);
      world = _World();
      world.control.delay = const Duration(microseconds: 50);
      late ProxyWish last;
      for (int click = 0; click < 200; click++) {
        if (dice.nextInt(12) == 0) {
          world.control.failNext();
        }
        last = _wish(
          isOn: dice.nextInt(3) > 0,
          link: LinkState.values[dice.nextInt(LinkState.values.length)],
          port: 7890 + dice.nextInt(2),
          isPortOpen: dice.nextInt(4) == 0,
        );
        world.update(last);
        if (dice.nextInt(3) == 0) {
          await Future<void>.delayed(Duration.zero);
        }
      }
      await world.tryTwice();
      final isWanted = last.isOn && last.link == .up;
      expect(world.proxy.value.trouble, isNull, reason: 'seed $seed');
      expect(
        world.proxy.value.state == .on,
        isWanted,
        reason: 'seed $seed: $last',
      );
      if (isWanted) {
        expect(world.control.port, last.port);
        expect(world.ports.opened, {last.port});
      }
      world.update(_wish(isOn: false));
      await world.tryTwice();
      expect(world.control.hold, ProxyHold.notHeld);
      expect(world.ports.opened, isEmpty);
      expect(world.ports.wrongTurns, isEmpty, reason: 'seed $seed');
    }
  });
}

ProxyWish _wish({
  bool isOn = true,
  LinkState link = .up,
  int port = 7890,
  bool isPortOpen = false,
}) => ProxyWish(
  isOn: isOn,
  link: link,
  port: port,
  bypass: _list,
  isPortOpen: isPortOpen,
);

final class _World {
  int inspections = 0;

  /// How often it cannot be found out what the last time has left behind.
  int failures = 0;
  final done = <String>[];
  final control = FakeProxy();
  late final ports = _Ports(done, control);
  late final proxy = SystemProxy(control: _Control(this), ports: ports);

  Future<void> wish({
    bool isOn = true,
    LinkState link = .up,
    int port = 7890,
    bool isPortOpen = false,
  }) async {
    update(_wish(isOn: isOn, link: link, port: port, isPortOpen: isPortOpen));
    await proxy.settled;
  }

  /// The first time may still meet the last failure.
  Future<void> tryTwice() async {
    for (int time = 0; time < 2; time++) {
      proxy.retry();
      await proxy.settled;
    }
  }

  /// A Core that goes takes its ports along.
  void update(ProxyWish wish) {
    if (wish.link != .up && wish.link != .paused) {
      ports.opened.clear();
    }
    proxy.update(wish);
  }
}

/// The pretended system, with what came true noted in the order it did.
final class _Control implements ProxyControl {
  _Control(this._world);

  final _World _world;

  FakeProxy get _fake => _world.control;

  @override
  Future<ProxyReport> takeOver({
    required int port,
    required List<String> bypass,
  }) async {
    final report = await _fake.takeOver(port: port, bypass: bypass);
    _world.done.add('take over $port');
    return report;
  }

  @override
  Future<ProxyReport> restore() async {
    final report = await _fake.restore();
    _world.done.add('restore');
    return report;
  }

  @override
  Future<ProxyReport> clearLeftovers({required int mixedPort}) {
    if (_world.failures > 0) {
      _world.failures -= 1;
      _fake.failNext();
    }
    return _fake.clearLeftovers(mixedPort: mixedPort);
  }

  @override
  Future<ProxyHold> inspect() {
    _world.inspections += 1;
    return _fake.inspect();
  }

  @override
  Stream<ProxyNotice> get notices => _fake.notices;
}

final class _Ports implements LocalPort {
  _Ports(this._done, this._control);

  final List<String> _done;
  final FakeProxy _control;
  final opened = <int>{};
  final wrongTurns = <String>[];
  bool isRefusing = false;

  @override
  Future<void> open(int port) async {
    if (isRefusing) {
      throw StateError('somebody else has $port');
    }
    opened.add(port);
    _done.add('open $port');
  }

  @override
  Future<void> close(int port) async {
    if (_control.hold == .held && _control.port == port) {
      wrongTurns.add('closed $port while the system leads there');
    }
    opened.remove(port);
    _done.add('close $port');
  }
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/src/bridge/api/common.dart' as wire;
import 'package:myntra_native/src/bridge/api/proxy.dart' as wire;
import 'package:myntra_native/src/real/proxy.dart';
import 'package:myntra_native/testing.dart';

import 'contract/proxy.dart';
import 'support.dart';

void main() {
  final system = _Wire()..install();

  group('fake', () => proxyContract(_FakeRig.new));
  group('real', () => proxyContract(() => _RealRig(system)));
}

final class _FakeRig implements ProxyRig {
  @override
  final FakeProxy proxy = FakeProxy();

  @override
  void missOne() => proxy.skips = const [skip];

  @override
  void cutOffBefore() => proxy.hold = ProxyHold.held;

  @override
  void changeBehindOurBack() => proxy.notify(ProxyNotice.changedByOthers);
}

final class _RealRig implements ProxyRig {
  _RealRig(this._system) {
    _system.reset();
  }

  final _Wire _system;

  @override
  final ProxyControl proxy = RealProxy();

  @override
  void missOne() => _system.missesOne = true;

  @override
  void cutOffBefore() => _system.hold = wire.ProxyHold.held;

  @override
  void changeBehindOurBack() {
    _system.hold = wire.ProxyHold.changedByOthers;
    _system.notices.add(wire.ProxyNotice.changedByOthers);
  }
}

final class _Wire extends PlayedWire {
  StreamController<wire.ProxyNotice> notices = StreamController();
  wire.ProxyHold hold = wire.ProxyHold.notHeld;
  bool missesOne = false;

  void reset() {
    unawaited(notices.close());
    notices = StreamController();
    hold = wire.ProxyHold.notHeld;
    missesOne = false;
  }

  @override
  Stream<wire.ProxyNotice> crateApiProxyProxyNotices() => notices.stream;

  @override
  Future<wire.ProxyReport> crateApiProxyProxyTakeOver({
    required wire.ProxyWish wish,
  }) async {
    hold = wire.ProxyHold.held;
    return missesOne
        ? const wire.ProxyReport(
            outcome: wire.ProxyOutcome.partly,
            skipped: [
              wire.ProxySkip(
                place: 'VPN',
                reason: wire.FailureKind.denied,
                osCode: 5,
              ),
            ],
            droppedBypass: [],
          )
        : _report(wire.ProxyOutcome.done);
  }

  @override
  Future<wire.ProxyReport> crateApiProxyProxyRestore() async {
    final wasHeld = hold == wire.ProxyHold.held;
    hold = wire.ProxyHold.notHeld;
    return _report(
      wasHeld ? wire.ProxyOutcome.done : wire.ProxyOutcome.nothingToDo,
    );
  }

  @override
  Future<wire.ProxyReport> crateApiProxyProxyClearLeftovers({
    required int mixedPort,
  }) async => _report(wire.ProxyOutcome.nothingToDo);

  @override
  Future<wire.ProxyHold> crateApiProxyProxyInspect() async => hold;

  wire.ProxyReport _report(wire.ProxyOutcome outcome) => wire.ProxyReport(
    outcome: outcome,
    skipped: const [],
    droppedBypass: const [],
  );
}

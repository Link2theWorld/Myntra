import 'dart:async';

import '../api/common.dart';
import '../api/proxy.dart';
import '../bridge/api/proxy.dart' as wire;
import 'wire.dart';

final class RealProxy implements ProxyControl {
  final _notices = StreamController<ProxyNotice>.broadcast();
  late final _events = Tap(
    wire.proxyNotices,
    (notice) => _notices.add(ProxyNotice.values.byName(notice.name)),
  );

  @override
  Future<ProxyReport> takeOver({
    required int port,
    required List<String> bypass,
  }) async {
    // The bridge would cut off what does not fit, and lead to another port.
    if (port < 1 || port > 65535) {
      throw const NativeFailure(FailureKind.invalid, 'proxy.port');
    }
    _events.open();
    return _report(
      () => wire.proxyTakeOver(
        wish: wire.ProxyWish(port: port, bypass: bypass),
      ),
    );
  }

  @override
  Future<ProxyReport> restore() => _report(wire.proxyRestore);

  /// What was cut off while it was connected is ours again from then on.
  @override
  Future<ProxyReport> clearLeftovers({required int mixedPort}) {
    _events.open();
    return _report(() => wire.proxyClearLeftovers(mixedPort: mixedPort));
  }

  Future<ProxyReport> _report(Future<wire.ProxyReport> Function() call) async {
    final report = await ask(call);
    return (
      outcome: ProxyOutcome.values.byName(report.outcome.name),
      skipped: [
        for (final skip in report.skipped)
          (place: skip.place, reason: skip.reason.opened, osCode: skip.osCode),
      ],
      droppedBypass: report.droppedBypass,
    );
  }

  @override
  Future<ProxyHold> inspect() async =>
      ProxyHold.values.byName((await ask(wire.proxyInspect)).name);

  @override
  Stream<ProxyNotice> get notices => _notices.stream;
}

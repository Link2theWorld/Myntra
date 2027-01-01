import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import '../support.dart';

const skip = (place: 'VPN', reason: FailureKind.denied, osCode: 5);

abstract class ProxyRig {
  ProxyControl get proxy;

  /// Makes the next take-over miss one place.
  void missOne();
  void changeBehindOurBack();
}

void proxyContract(ProxyRig Function() make) {
  late ProxyRig rig;

  setUp(() => rig = make());

  Future<ProxyReport> takeOver() =>
      rig.proxy.takeOver(port: 7890, bypass: const ['localhost']);

  test('it is held from taking over to restoring', () async {
    expect(await rig.proxy.inspect(), ProxyHold.notHeld);
    expect((await takeOver()).outcome, ProxyOutcome.done);
    expect(await rig.proxy.inspect(), ProxyHold.held);
    expect((await rig.proxy.restore()).outcome, ProxyOutcome.done);
    expect(await rig.proxy.inspect(), ProxyHold.notHeld);
    expect((await rig.proxy.restore()).outcome, ProxyOutcome.nothingToDo);
  });

  test('a place that was missed is an answer and not a failure', () async {
    rig.missOne();
    final report = await takeOver();
    expect(report.outcome, ProxyOutcome.partly);
    expect(report.skipped, [skip]);
  });

  test('a change by somebody else is told', () async {
    await takeOver();
    final notices = <ProxyNotice>[];
    final events = rig.proxy.notices.listen(notices.add);
    rig.changeBehindOurBack();
    await settle();
    expect(notices, [ProxyNotice.changedByOthers]);
    expect(await rig.proxy.inspect(), ProxyHold.changedByOthers);
    await events.cancel();
  });
}

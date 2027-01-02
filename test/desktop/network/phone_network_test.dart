import 'package:fl_clash/desktop/network/phone_network.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

void main() {
  late PhoneNetwork network;
  late List<NetworkMoment> told;

  void check(String name, Future<void> Function(WidgetTester tester) body) =>
      testWidgets(name, (tester) async {
        network = PhoneNetwork();
        told = [];
        network.moments.listen(told.add);
        await body(tester);
        network.dispose();
      });

  List<NetworkPhase> phases() => [for (final moment in told) moment.phase];

  check('the first report is how it is, and each other one a change', (
    tester,
  ) async {
    network.report(hasVpn: false);
    await tester.pump();
    expect(phases(), [NetworkPhase.baseline]);
    network.report(hasVpn: false);
    await tester.pump(const Duration(milliseconds: 100));
    network.report(hasVpn: true);
    await tester.pump(const Duration(milliseconds: 299));
    expect(phases(), [NetworkPhase.baseline, NetworkPhase.changed]);
    await tester.pump(const Duration(milliseconds: 1));
    expect(phases().last, NetworkPhase.settled);
    expect(told.last.causes, {NetworkCause.route, NetworkCause.otherVpn});
    expect(told.last.otherVpn, isTrue);
    expect(told.map((moment) => moment.sequence), [0, 1, 2]);
  });

  check('a network that never rests is told after a second', (tester) async {
    network.report(hasVpn: false);
    for (int round = 0; round < 12; round++) {
      network.report(hasVpn: round.isEven);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(milliseconds: 300));
    expect(phases(), [
      NetworkPhase.baseline,
      NetworkPhase.changed,
      NetworkPhase.settled,
      NetworkPhase.changed,
      NetworkPhase.settled,
    ]);
  });

  check('whoever listens later gets how it is now', (tester) async {
    network.report(hasVpn: false);
    network.report(hasVpn: true);
    await tester.pump(const Duration(seconds: 1));
    final later = <NetworkMoment>[];
    network.moments.listen(later.add);
    await tester.pump();
    expect(later.single.phase, NetworkPhase.baseline);
    expect(later.single.causes, isEmpty);
    expect(later.single.otherVpn, isTrue);
    expect(network.latest, told.last);
  });
}

import 'package:fl_clash/desktop/network/network_changes.dart';
import 'package:fl_clash/desktop/network/reconnector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/testing.dart';

void main() {
  testWidgets('a minute without a network ends with a connection', (
    tester,
  ) async {
    final network = FakeNetwork();
    final tries = <DateTime>[];
    final reconnector = Reconnector(() async {
      tries.add(tester.binding.clock.now());
      return network.latest?.online ?? false;
    });
    final app = _App(reconnector);
    final changes = NetworkChanges(watch: network, duties: app);
    await tester.pump();

    network.change({.link}, online: false);
    reconnector.broke();
    for (int second = 0; second < 60; second++) {
      await tester.pump(const Duration(seconds: 1));
    }
    expect(reconnector.value, ReconnectState.givenUp);
    expect(changes.value.isOnline, isFalse);
    expect(app.exitChecks, 0);

    final back = tester.binding.clock.now();
    tries.clear();
    network.change({.link}, online: true);
    await tester.pump(const Duration(milliseconds: 100));
    expect(reconnector.value, ReconnectState.idle);
    expect(tries.single.difference(back).inSeconds, 0);
    expect(app.exitChecks, 1);

    tries.clear();
    network.change({.route});
    await tester.pump(const Duration(minutes: 2));
    expect(tries, isEmpty, reason: 'the Core stays as it is');
    changes.dispose();
    reconnector.dispose();
  });
}

final class _App implements NetworkDuties {
  final Reconnector _reconnector;
  int exitChecks = 0;

  _App(this._reconnector);

  @override
  void updateCore() {}

  @override
  void checkExitAgain() => exitChecks += 1;

  @override
  void networkIsBack() => _reconnector.networkIsBack();
}

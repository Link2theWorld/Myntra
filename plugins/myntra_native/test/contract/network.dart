import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import '../support.dart';

abstract class NetworkRig {
  NetworkWatch get network;
  void change(Set<NetworkCause> causes, {required bool online});
}

void networkContract(NetworkRig Function() make) {
  late NetworkRig rig;

  setUp(() => rig = make());

  test('every listener starts with how it is', () async {
    final seen = <NetworkMoment>[];
    final first = rig.network.moments.listen(seen.add);
    await settle();
    expect(seen.single.phase, NetworkPhase.baseline);
    rig.change({NetworkCause.route, NetworkCause.dns}, online: false);
    await settle();
    expect(seen.map((moment) => moment.phase), [
      NetworkPhase.baseline,
      NetworkPhase.changed,
      NetworkPhase.settled,
    ]);
    expect(seen.last.causes, {NetworkCause.dns, NetworkCause.route});
    expect(seen.last.online, isFalse);

    final later = <NetworkMoment>[];
    final second = rig.network.moments.listen(later.add);
    await settle();
    expect(later.single.sequence, seen.last.sequence);
    expect(later.single.phase, NetworkPhase.baseline);
    expect(later.single.causes, isEmpty);
    expect(later.single.online, isFalse);
    expect(rig.network.latest?.phase, NetworkPhase.settled);
    await first.cancel();
    await second.cancel();
  });

  test(
    'the numbers go up by one, and tell of a moment that is missing',
    () async {
      final seen = <NetworkMoment>[];
      final listening = rig.network.moments.listen(seen.add);
      await settle();
      rig.change({NetworkCause.woke}, online: true);
      rig.change({NetworkCause.otherVpn}, online: true);
      await settle();
      final first = seen.first.sequence;
      expect(seen.map((moment) => moment.sequence - first), [0, 1, 2, 3, 4]);
      await listening.cancel();
    },
  );
}

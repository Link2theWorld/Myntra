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
    expect(rig.network.latest, same(later.single));
    await first.cancel();
    await second.cancel();
  });
}

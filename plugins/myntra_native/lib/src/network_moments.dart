import 'dart:async';

import 'api/network.dart';
import 'streams.dart';

/// Whoever listens later gets the last moment first, but as what is the case now and
/// not as a change, which has long been dealt with.
Stream<NetworkMoment> momentsOf(Latest<NetworkMoment> latest) =>
    Stream.multi((listener) {
      bool isFirst = true;
      listener.onCancel = latest.stream.listen((moment) {
        listener.add(isFirst ? moment.asBaseline : moment);
        isFirst = false;
      }).cancel;
    });

extension on NetworkMoment {
  NetworkMoment get asBaseline => (
    sequence: sequence,
    phase: NetworkPhase.baseline,
    causes: const {},
    online: online,
    otherVpn: otherVpn,
  );
}

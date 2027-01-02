import '../api/network.dart';
import '../bridge/api/network.dart' as wire;
import '../network_moments.dart';
import '../streams.dart';
import 'wire.dart';

final class RealNetwork implements NetworkWatch {
  final _moments = Latest<NetworkMoment>();
  late final _events = Tap(
    wire.networkMoments,
    (moment) => _moments.add(moment.opened),
  );

  @override
  NetworkMoment? get latest => _moments.value;

  @override
  Stream<NetworkMoment> get moments {
    _events.open();
    return momentsOf(_moments);
  }

  @override
  void setOwnTunnel(String? name) => wire.networkSetOwnTunnel(name: name);
}

extension on wire.NetworkMoment {
  NetworkMoment get opened => (
    sequence: sequence,
    phase: NetworkPhase.values.byName(phase.name),
    causes: {
      for (final cause in causes) NetworkCause.values.byName(cause.name),
    },
    online: online,
    otherVpn: otherVpn,
  );
}

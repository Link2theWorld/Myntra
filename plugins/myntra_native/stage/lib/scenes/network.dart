import 'package:myntra_native/myntra_native.dart';

import '../scene.dart';

final class NetworkScene extends Scene {
  NetworkScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'watch': (_) {
      native.network.moments.listen(
        (moment) => report('network.moment', _details(moment)),
      );
      return null;
    },
    'first': (_) async => _details(await native.network.moments.first),
    'own': (order) {
      native.network.setOwnTunnel(order['name'] as String?);
      return null;
    },
  };

  Json _details(NetworkMoment moment) => {
    'sequence': moment.sequence,
    'phase': moment.phase.name,
    'causes': [for (final cause in moment.causes) cause.name],
    'online': moment.online,
    'otherVpn': moment.otherVpn,
  };
}

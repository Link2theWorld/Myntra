import '../scene.dart';

final class NetworkScene extends Scene {
  NetworkScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'watch': (_) {
      native.network.moments.listen(
        (moment) => report('network.moment', {
          'sequence': moment.sequence,
          'phase': moment.phase.name,
          'causes': [for (final cause in moment.causes) cause.name],
          'online': moment.online,
          'otherVpn': moment.otherVpn,
        }),
      );
      return null;
    },
  };
}

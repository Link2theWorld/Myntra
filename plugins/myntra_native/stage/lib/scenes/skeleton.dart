import '../scene.dart';

/// What the way over the bridge costs, whatever is called.
final class SkeletonScene extends Scene {
  SkeletonScene(super.native, super.report);

  static const _rounds = 2000;

  @override
  Map<String, Act> get acts => {
    'speed': (_) async => {
      'straightMicroseconds': _each(() => native.network.setOwnTunnel(null)),
      'roundTripMicroseconds': await _eachTrip(
        () => native.launch.readMachineDword('', ''),
      ),
    },
  };

  double _each(void Function() call) {
    final watch = Stopwatch()..start();
    for (int round = 0; round < _rounds; round++) {
      call();
    }
    return watch.elapsedMicroseconds / _rounds;
  }

  Future<double> _eachTrip(Future<void> Function() call) async {
    final watch = Stopwatch()..start();
    for (int round = 0; round < _rounds; round++) {
      await call();
    }
    return watch.elapsedMicroseconds / _rounds;
  }
}

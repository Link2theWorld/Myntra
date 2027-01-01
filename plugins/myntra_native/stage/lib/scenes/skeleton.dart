import '../backdrop.dart';
import '../scene.dart';

/// What the way over the bridge costs, whatever is called. A call that waits for its
/// answer is timed twice: with nothing else to do, and while a picture is drawn 60
/// times a second on the same thread.
final class SkeletonScene extends Scene {
  SkeletonScene(super.native, super.report);

  static const _rounds = 2000;

  @override
  Map<String, Act> get acts => {
    'speed': (_) async {
      final drawing = await _trips();
      Backdrop.isStill.value = true;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final still = await _trips();
      Backdrop.isStill.value = false;
      return {'straight': _straight(), 'still': still, 'drawing': drawing};
    },
  };

  /// In microseconds.
  double _straight() {
    final watch = Stopwatch()..start();
    for (int round = 0; round < _rounds; round++) {
      native.network.setOwnTunnel(null);
    }
    return watch.elapsedMicroseconds / _rounds;
  }

  /// The one in the middle and the one that only each twentieth is slower than.
  Future<Json> _trips() async {
    final took = <int>[];
    for (int round = 0; round < _rounds; round++) {
      final watch = Stopwatch()..start();
      await native.launch.readMachineDword('', '');
      took.add(watch.elapsedMicroseconds);
    }
    took.sort();
    return {'middle': took[_rounds ~/ 2], 'slow': took[_rounds * 19 ~/ 20]};
  }
}

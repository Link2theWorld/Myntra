import 'dart:async';
import 'dart:isolate';

import '../backdrop.dart';
import '../scene.dart';

/// What the way over the bridge costs, whatever is called. A call that waits for its
/// answer is timed with nothing else to do and while a picture is drawn 60 times a
/// second on the same thread, and so is a message Dart sends to itself: what that
/// takes is the turn of Flutter, and no bridge can be faster.
final class SkeletonScene extends Scene {
  SkeletonScene(super.native, super.report);

  static const _rounds = 2000;

  @override
  Map<String, Act> get acts => {
    'presses': (_) {
      Backdrop.onPress = (press) => report('skeleton.pressed', {
        'x': press.localPosition.dx,
        'y': press.localPosition.dy,
        'buttons': press.buttons,
      });
      return null;
    },
    'speed': (_) async {
      final drawing = await _trips(_overTheBridge);
      Backdrop.isStill.value = true;
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final still = await _trips(_overTheBridge);
      final alone = await _trips(_toItself);
      Backdrop.isStill.value = false;
      return {
        'straight': _straight(),
        'still': still,
        'alone': alone,
        'drawing': drawing,
      };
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

  Future<void> _overTheBridge() => native.launch.readMachineDword('', '');

  Future<void> _toItself() {
    final came = Completer<void>();
    final port = RawReceivePort();
    port.handler = (_) {
      port.close();
      came.complete();
    };
    port.sendPort.send(null);
    return came.future;
  }

  /// In microseconds: the one in the middle, and one that only every twentieth is
  /// slower than.
  Future<Json> _trips(Future<void> Function() trip) async {
    final took = <int>[];
    for (int round = 0; round < _rounds; round++) {
      final watch = Stopwatch()..start();
      await trip();
      took.add(watch.elapsedMicroseconds);
    }
    took.sort();
    return {'middle': took[_rounds ~/ 2], 'slow': took[_rounds * 19 ~/ 20]};
  }
}

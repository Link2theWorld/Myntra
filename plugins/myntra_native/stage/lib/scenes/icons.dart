import 'dart:async';
import 'dart:math';

import '../scene.dart';

final class IconsScene extends Scene {
  IconsScene(super.native, super.report);

  @override
  Map<String, Act> get acts => {
    'find': (order) async {
      final icon = await native.icons.find(
        order['program'] as String,
        pid: order['pid'] as int?,
        pixels: order['pixels'] as int? ?? 64,
      );
      return {'kind': icon.kind.name, 'file': icon.file};
    },
    'many': (order) => _many(
      (order['programs'] as List).cast<String>(),
      order['pixels'] as int,
    ),
  };

  /// All at once, as a page does that has just been opened, and in milliseconds how
  /// long it took and the longest that nothing else had its turn here.
  Future<Json> _many(List<String> programs, int pixels) async {
    final watch = Stopwatch()..start();
    int last = 0;
    int longest = 0;
    final turns = Timer.periodic(const Duration(milliseconds: 1), (_) {
      final now = watch.elapsedMicroseconds;
      longest = max(longest, now - last);
      last = now;
    });
    final icons = await Future.wait([
      for (final program in programs)
        native.icons.find(program, pixels: pixels),
    ]);
    final took = watch.elapsedMicroseconds;
    turns.cancel();
    final kinds = <String, int>{};
    for (final icon in icons) {
      kinds.update(icon.kind.name, (count) => count + 1, ifAbsent: () => 1);
    }
    return {'took': took / 1000, 'pause': longest / 1000, 'kinds': kinds};
  }
}

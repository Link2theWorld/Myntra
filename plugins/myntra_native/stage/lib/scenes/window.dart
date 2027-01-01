import 'dart:async';
import 'dart:ui';

import 'package:flutter/scheduler.dart';
import 'package:myntra_native/myntra_native.dart';

import '../scene.dart';

final class WindowScene extends Scene {
  WindowScene(super.native, super.report);

  final _pretended = StreamController<WindowSnapshot>.broadcast();
  int _frames = 0;
  bool _isCounting = false;

  @override
  Map<String, Act> get acts => {
    'open': (_) async {
      final opened = await native.window.open(
        title: 'Myntra Stage',
        look: (background: const Color(0xFFFFFFFF), dark: false),
      );
      return {'visible': opened.visible, 'scale': opened.scale};
    },
    'show': (_) => native.window.show(),
    'hide': (_) => native.window.hide(),
    'frames': (_) => _countFrames(),
    'pretend': (order) => _pretend(order),
  };

  /// How many were drawn since the last time, and what the interface believes.
  Json _countFrames() {
    final binding = SchedulerBinding.instance;
    if (!_isCounting) {
      _isCounting = true;
      binding.addPersistentFrameCallback((_) => _frames++);
    }
    final frames = _frames;
    _frames = 0;
    return {
      'drawn': frames,
      'state': binding.lifecycleState?.name,
      'enabled': binding.framesEnabled,
    };
  }

  /// Lets the frames follow a window that is only said to be there.
  Object? _pretend(Json order) {
    MyntraBinding.ensureInitialized().follow(_pretended.stream);
    _pretended.add(
      WindowSnapshot(
        visible: order['visible'] as bool? ?? true,
        minimized: order['minimized'] as bool? ?? false,
        screenDark: order['screenDark'] as bool? ?? false,
      ),
    );
    return null;
  }
}

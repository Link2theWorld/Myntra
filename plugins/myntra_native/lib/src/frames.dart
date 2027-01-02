import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'api/window.dart';

/// From what shows the most to what shows nothing. Nothing is drawn from `hidden` on.
const _order = [
  AppLifecycleState.resumed,
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
  AppLifecycleState.detached,
];

/// Draws nothing while nobody can see the window. Every engine gets that wrong
/// somewhere, so what it says counts only as far as the window agrees.
mixin SeenWindowBinding on WidgetsBinding {
  AppLifecycleState? _engine;
  WindowSnapshot _window = const WindowSnapshot(visible: true);
  bool _isOutdated = false;
  StreamSubscription<WindowSnapshot>? _snapshots;

  @override
  void initInstances() {
    super.initInstances();
    _engine = lifecycleState;
    SystemChannels.lifecycle.setMessageHandler((message) async {
      _engine = AppLifecycleState.values
          .where((state) => '$state' == message)
          .firstOrNull;
      _isOutdated = false;
      _settle();
      return null;
    });
    unawaited(waitUntilFirstFrameRasterized.then((_) => _settle()));
  }

  void follow(Stream<WindowSnapshot> snapshots) {
    unawaited(_snapshots?.cancel());
    _snapshots = snapshots.listen((now) {
      final before = _window;
      _window = now;
      // The engine does not always notice that the window is back.
      _isOutdated |=
          now.isSeen && !before.isSeen || now.focused && !before.focused;
      _settle();
    });
  }

  /// A window is only shown once there is a picture to show, so the first one is
  /// drawn whether or not it can be seen.
  AppLifecycleState get _next {
    final engine = _engine ?? AppLifecycleState.resumed;
    return switch (engine) {
      AppLifecycleState.resumed || AppLifecycleState.inactive =>
        _window.isSeen || !firstFrameRasterized
            ? engine
            : AppLifecycleState.hidden,
      AppLifecycleState.hidden when _window.isSeen && _isOutdated =>
        _window.focused
            ? AppLifecycleState.resumed
            : AppLifecycleState.inactive,
      AppLifecycleState.hidden when !firstFrameRasterized =>
        AppLifecycleState.inactive,
      _ => engine,
    };
  }

  void _settle() {
    for (final state in _steps(lifecycleState, _next)) {
      handleAppLifecycleStateChanged(state);
      SystemChrome.handleAppLifecycleStateChanged(state);
    }
  }
}

/// A listener in a debug build fails when a state in between is left out. From
/// `detached` the way back starts at `resumed`.
Iterable<AppLifecycleState> _steps(
  AppLifecycleState? from,
  AppLifecycleState to,
) sync* {
  final end = _order.indexOf(to);
  if (from == null) {
    yield to;
    return;
  }
  int at = _order.indexOf(from);
  if (from == AppLifecycleState.detached && to != from) {
    at = -1;
  }
  while (at != end) {
    at += at < end ? 1 : -1;
    yield _order[at];
  }
}

/// The binding of the app. It has to be made before any other.
final class MyntraBinding extends WidgetsFlutterBinding with SeenWindowBinding {
  static final MyntraBinding instance = MyntraBinding._();

  MyntraBinding._();

  static MyntraBinding ensureInitialized() => instance;
}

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
  bool _isSeen = true;
  StreamSubscription<WindowSnapshot>? _window;

  @override
  void initInstances() {
    super.initInstances();
    _engine = lifecycleState;
    SystemChannels.lifecycle.setMessageHandler((message) async {
      _engine = AppLifecycleState.values
          .where((state) => '$state' == message)
          .firstOrNull;
      _settle();
      return null;
    });
  }

  void follow(Stream<WindowSnapshot> snapshots) {
    unawaited(_window?.cancel());
    _window = snapshots.listen((snapshot) {
      _isSeen = snapshot.isSeen;
      _settle();
    });
  }

  void _settle() {
    final engine = _engine ?? AppLifecycleState.resumed;
    final isHidden = !_isSeen && _order.indexOf(engine) < 2;
    final next = isHidden ? AppLifecycleState.hidden : engine;
    for (final state in _steps(lifecycleState, next)) {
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

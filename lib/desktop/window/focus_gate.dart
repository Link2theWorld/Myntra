import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:myntra_native/myntra_native.dart';

/// Nothing below takes the keyboard while the window is hidden, and what had it gets it
/// back with the window. On Windows a hidden window that takes it throws a game out of
/// its full screen.
class WindowFocusGate extends StatefulWidget {
  final AppWindow window;
  final Widget child;

  const WindowFocusGate({super.key, required this.window, required this.child});

  @override
  State<WindowFocusGate> createState() => _WindowFocusGateState();
}

class _WindowFocusGateState extends State<WindowFocusGate> {
  final _scope = FocusScopeNode(debugLabel: 'WindowFocusGate');
  late final StreamSubscription<WindowSnapshot> _snapshots;
  FocusNode? _left;

  @override
  void initState() {
    super.initState();
    _scope.canRequestFocus = widget.window.snapshot.visible;
    _snapshots = widget.window.snapshots.listen(_follow);
  }

  @override
  void dispose() {
    unawaited(_snapshots.cancel());
    _scope.dispose();
    super.dispose();
  }

  void _follow(WindowSnapshot now) {
    if (now.visible == _scope.canRequestFocus) {
      return;
    }
    if (!now.visible) {
      _left = _scope.hasFocus ? FocusManager.instance.primaryFocus : null;
    }
    _scope.canRequestFocus = now.visible;
    if (now.visible) {
      // Asked any sooner, it would be turned down.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _giveBack())
        ..scheduleFrame();
    }
  }

  void _giveBack() {
    final left = _left;
    _left = null;
    final isTaken = FocusManager.instance.primaryFocus is! FocusScopeNode?;
    if (mounted && !isTaken && (left?.context?.mounted ?? false)) {
      left?.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) => FocusScope.withExternalFocusNode(
    focusScopeNode: _scope,
    child: widget.child,
  );
}

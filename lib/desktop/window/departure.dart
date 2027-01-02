import 'dart:async';

import 'package:fl_clash/desktop/window/deadline.dart';
import 'package:myntra_native/myntra_native.dart';

/// What the rest of the app has to do before the program may end.
abstract interface class DepartureSteps {
  /// The network is cut off but for Myntra. Ended halfway, it would stay that way.
  bool get isProtected;

  Future<void> save();

  Future<void> dismissTray();

  /// Puts the system proxy back, or [forUpdate] leaves it as it is to the next version.
  /// Put back, every browser would get out directly until that one has started.
  Future<void> leaveProxy({required bool forUpdate});

  /// Stops the core and lets go of the network. [forUpdate] keeps the network cut off,
  /// and has the next version connect by itself.
  Future<void> stopCore({required bool forUpdate});

  void end();

  void onFailure(String step, Object error, StackTrace trace);
}

/// The way out, which is only gone once. Each step happens even when the one before
/// failed or hangs, and the program ends in time whatever becomes of them.
final class Departure {
  /// From the first step to the end.
  static const limit = Duration(seconds: 3);
  static const protectedLimit = Duration(seconds: 10);

  /// How long the next step waits for one that hangs. Together they leave the core time
  /// to stop.
  static const _patience = (
    save: Duration(seconds: 1),
    tray: Duration(milliseconds: 300),
    proxy: Duration(seconds: 1),
    window: Duration(milliseconds: 300),
  );

  final AppWindow _window;
  final DepartureSteps _steps;
  final Future<void> Function(Duration limit) _endAfter;
  Future<void>? _leaving;
  Future<void>? _saving;
  bool _savesNothing = false;

  Departure({
    required AppWindow window,
    required DepartureSteps steps,
    Future<void> Function(Duration limit) endAfter = endAfter,
  }) : _window = window,
       _steps = steps,
       _endAfter = endAfter;

  bool get hasBegun => _leaving != null;

  /// Everything but the end itself, for which whoever asked may still have to hear the
  /// answer. Every call gets the same one.
  Future<void> begin({bool forUpdate = false}) =>
      _leaving ??= _leave(forUpdate: forUpdate);

  void end() => _steps.end();

  /// For the end of the session on Windows, which may still be called off.
  Future<void> save() => _saving ??= _save().whenComplete(() => _saving = null);

  /// After all data was deleted, nothing may bring it back. Completes once nothing is
  /// being saved any more.
  Future<void> saveNothing() async {
    _savesNothing = true;
    await _saving;
  }

  Future<void> _save() async {
    if (!_savesNothing) {
      await _try('save', _steps.save);
    }
  }

  Future<void> _leave({required bool forUpdate}) async {
    unawaited(
      _try(
        'deadline',
        () => _endAfter(_steps.isProtected ? protectedLimit : limit),
      ),
    );
    await _try(
      'leaving',
      () async => _window.setLeaving(true, forUpdate: forUpdate),
    );
    await _try('save', save, _patience.save);
    await _try('tray', _steps.dismissTray, _patience.tray);
    await _try(
      'proxy',
      () => _steps.leaveProxy(forUpdate: forUpdate),
      _patience.proxy,
    );
    await _try('window', _window.hide, _patience.window);
    await _try('core', () => _steps.stopCore(forUpdate: forUpdate));
  }

  Future<void> _try(
    String step,
    Future<void> Function() work, [
    Duration? patience,
  ]) async {
    try {
      final done = work();
      await (patience == null ? done : done.timeout(patience));
    } on Object catch (error, trace) {
      _steps.onFailure(step, error, trace);
    }
  }
}

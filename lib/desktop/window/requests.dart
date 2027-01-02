import 'dart:async';

import 'package:fl_clash/desktop/window/departure.dart';
import 'package:flutter/foundation.dart';
import 'package:myntra_native/myntra_native.dart';

/// What becomes of the close button, and of whoever wants the program to end.
final class WindowRequests {
  final AppWindow _window;
  final Departure _departure;

  /// The setting to keep running in the tray.
  final bool Function() _closesToTray;

  /// Asks the user when there is something to lose.
  final Future<bool> Function() _mayLeave;
  final void Function(Object error, StackTrace trace) _onError;
  final _heard = <StreamSubscription<void>>[];
  Future<bool>? _asking;

  WindowRequests({
    required AppWindow window,
    required Departure departure,
    required bool Function() closesToTray,
    required Future<bool> Function() mayLeave,
    required void Function(Object error, StackTrace trace) onError,
  }) : _window = window,
       _departure = departure,
       _closesToTray = closesToTray,
       _mayLeave = mayLeave,
       _onError = onError {
    _heard.addAll([
      window.closeRequests.listen((_) => _run(_close)),
      window.quitRequests.listen((request) => _run(() => _quit(request))),
    ]);
  }

  Future<void> dispose() async {
    for (final heard in _heard) {
      await heard.cancel();
    }
  }

  /// For the menus and the page of the app that offer to quit.
  Future<void> leave() async {
    if (await _isAllowed()) {
      await _departure.begin();
      _departure.end();
    }
  }

  Future<void> _close() => _closesToTray() ? _window.hide() : leave();

  Future<void> _quit(QuitRequest request) async {
    switch (request.reason) {
      case QuitReason.user when !await _isAllowed():
        request.answer(leave: false);
        return;
      // Somebody may still call it off, and then Myntra goes on as if nothing was.
      case QuitReason.session
          when defaultTargetPlatform == TargetPlatform.windows:
        await _departure.save();
        request.answer(leave: true);
        return;
      case final reason:
        await _departure.begin(forUpdate: reason == QuitReason.installer);
    }
    request.answer(leave: true);
    _departure.end();
  }

  /// Once only, however many want to know.
  Future<bool> _isAllowed() async {
    if (_departure.hasBegun) {
      return true;
    }
    final asking = _asking ??= _mayLeave().whenComplete(() => _asking = null);
    return await asking || _departure.hasBegun;
  }

  void _run(Future<void> Function() work) =>
      unawaited(work().onError<Object>(_onError));
}

import 'dart:async';

import 'package:myntra_native/myntra_native.dart';

/// Saves where the window was left, as soon as the system says that it rests. Only the
/// last place counts: one that waits for the disk is dropped when a newer one comes.
final class PlacementKeeper {
  final Future<void> Function(SavedPlacement placement) _save;
  final void Function(Object error, StackTrace trace) _onError;
  late final StreamSubscription<SavedPlacement> _placements;
  SavedPlacement? _next;
  Future<void>? _writing;

  PlacementKeeper({
    required AppWindow window,
    required Future<void> Function(SavedPlacement placement) save,
    required void Function(Object error, StackTrace trace) onError,
  }) : _save = save,
       _onError = onError {
    _placements = window.placements.listen(_take);
  }

  /// Once everything that was told so far is saved.
  Future<void> get saved => _writing ?? Future.value();

  /// Saves nothing from now on. Completes once nothing is being saved any more.
  Future<void> close() async {
    _next = null;
    await _placements.cancel();
    await saved;
  }

  void _take(SavedPlacement placement) {
    _next = placement;
    _writing ??= _write();
  }

  Future<void> _write() async {
    while (true) {
      final placement = _next;
      if (placement == null) {
        break;
      }
      _next = null;
      try {
        await _save(placement);
      } on Object catch (error, trace) {
        _onError(error, trace);
      }
    }
    _writing = null;
  }
}

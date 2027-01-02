import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:myntra_native/myntra_native.dart';

import 'combination.dart';
import 'settings.dart';

/// How a hotkey is doing. [shownAs] is there where the desktop has the last word on the
/// keys, and is what to show then.
typedef ShortcutState = ({ShortcutProblem? problem, String? shownAs});

final class ShortcutKeeper
    extends ValueNotifier<Map<ShortcutAction, ShortcutState>> {
  ShortcutKeeper(
    this._shortcuts, {
    required String Function(ShortcutAction action) describe,
    required void Function(ShortcutAction action) onPress,
    required void Function(Object error, StackTrace trace) onFailure,
  }) : _describe = describe,
       _onFailure = onFailure,
       super(const {}) {
    _presses = _shortcuts.presses.listen((id) {
      final action = ShortcutAction.of(id);
      final isWanted = _settings.combinations.containsKey(action);
      if (action != null && isWanted && !_isPaused) {
        onPress(action);
      }
    });
  }

  final GlobalShortcuts _shortcuts;
  final String Function(ShortcutAction action) _describe;
  final void Function(Object error, StackTrace trace) _onFailure;
  late final StreamSubscription<String> _presses;
  ShortcutSettings _settings = const ShortcutSettings({});
  bool _isPaused = false;
  bool _isOver = false;
  bool _isBehind = false;
  bool _startsOver = false;
  bool _isWorking = false;
  Future<void> _work = Future.value();

  bool get isUpToTheSystem =>
      value.values.any((state) => state.shownAs != null || _asks(state));

  static bool _asks(ShortcutState state) =>
      state.problem == ShortcutProblem.needsConsent;

  Future<void> update(ShortcutSettings settings) {
    if (mapEquals(settings.combinations, _settings.combinations)) {
      return _work;
    }
    _settings = settings;
    return _settle();
  }

  /// Whoever had one of ours may have let go of it meanwhile.
  Future<void> retry() => _settle();

  /// A desktop asks the user only once for the same hotkeys.
  Future<void> askAgain() {
    _startsOver = true;
    return _settle();
  }

  /// While a new one is recorded the old ones would be caught on the way.
  Future<void> pause() {
    _isPaused = true;
    return isUpToTheSystem ? Future.value() : _settle();
  }

  Future<void> resume() {
    _isPaused = false;
    return _settle();
  }

  Future<ShortcutProblem?> check(
    ShortcutAction action,
    Combination combination,
  ) async =>
      combination.objection ??
      await _shortcuts.check(_shortcut(action, combination));

  Future<void> _settle() {
    _isBehind = true;
    return _isWorking ? _work : _work = _catchUp();
  }

  Future<void> _catchUp() async {
    _isWorking = true;
    while (_isBehind && !_isOver) {
      _isBehind = false;
      final isPaused = _isPaused && !isUpToTheSystem;
      try {
        if (_startsOver) {
          _startsOver = false;
          await _shortcuts.apply(const []);
        }
        final results = await _shortcuts.apply([
          if (!isPaused)
            for (final MapEntry(:key, :value) in _settings.combinations.entries)
              _shortcut(key, value),
        ]);
        if (!isPaused && !_isOver) {
          value = {
            for (final result in results)
              ?ShortcutAction.of(result.id): (
                problem: result.problem,
                shownAs: result.shownAs,
              ),
          };
        }
      } on Object catch (error, trace) {
        _onFailure(error, trace);
      }
    }
    _isWorking = false;
  }

  Shortcut _shortcut(ShortcutAction action, Combination combination) =>
      Shortcut(
        action.name,
        usbKey: combination.usbKey,
        modifiers: combination.modifiers,
        description: _describe(action),
        runs: action.runs,
      );

  @override
  void dispose() {
    _isOver = true;
    unawaited(_presses.cancel());
    super.dispose();
  }
}

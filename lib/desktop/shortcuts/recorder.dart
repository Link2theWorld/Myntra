import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show KeyEventResult;
import 'package:myntra_native/myntra_native.dart';

import 'combination.dart';

@immutable
final class Recording {
  const Recording({this.modifiers = const {}, this.usbKey});

  final Set<ShortcutModifier> modifiers;
  final int? usbKey;

  Combination? get combination => switch (usbKey) {
    null => null,
    final usbKey => Combination(usbKey, modifiers),
  };

  @override
  bool operator ==(Object other) =>
      other is Recording &&
      other.usbKey == usbKey &&
      setEquals(other.modifiers, modifiers);

  @override
  int get hashCode => Object.hash(usbKey, Object.hashAllUnordered(modifiers));
}

final class ShortcutRecorder extends ValueNotifier<Recording> {
  ShortcutRecorder({required this.onClose}) : super(const Recording());

  /// Escape by itself.
  final VoidCallback onClose;

  final _down = <PhysicalKeyboardKey>{};

  KeyEventResult handle(KeyEvent event) {
    final key = event.physicalKey;
    switch (event) {
      case KeyDownEvent():
        _press(key);
      case KeyUpEvent():
        _release(key);
    }
    return KeyEventResult.handled;
  }

  /// The keys that were down when another window came to the front are not heard of
  /// again.
  void forget() {
    _down.clear();
    if (value.usbKey == null) {
      value = const Recording();
    }
  }

  Set<ShortcutModifier> get _held => {
    for (final key in _down) ?modifierOf(key),
  };

  void _press(PhysicalKeyboardKey key) {
    if (key == PhysicalKeyboardKey.capsLock || key == PhysicalKeyboardKey.fn) {
      return;
    }
    _down.add(key);
    if (modifierOf(key) != null) {
      if (_down.every((key) => modifierOf(key) != null)) {
        value = Recording(modifiers: _held);
      }
      return;
    }
    if (key == PhysicalKeyboardKey.escape && _held.isEmpty) {
      _down.clear();
      onClose();
      return;
    }
    value = Recording(modifiers: _held, usbKey: key.usbHidUsage);
  }

  void _release(PhysicalKeyboardKey key) {
    _down.remove(key);
    if (value.usbKey == null) {
      value = Recording(modifiers: _held);
    }
  }
}

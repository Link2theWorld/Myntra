import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:myntra_native/myntra_native.dart';

/// A place on the keyboard and what is held with it. [usbKey] is the number Flutter
/// gives the physical key.
@immutable
final class Combination {
  const Combination(this.usbKey, this.modifiers);

  final int usbKey;
  final Set<ShortcutModifier> modifiers;

  /// Why nobody may choose it from now on. One that was chosen before stays: Shift
  /// with a letter is how a capital is typed.
  ShortcutProblem? get objection {
    if (!_names.containsKey(usbKey)) {
      return ShortcutProblem.keyNotUsable;
    }
    final isHeld = modifiers.any(
      (modifier) => modifier != ShortcutModifier.shift,
    );
    final hasShift = modifiers.contains(ShortcutModifier.shift);
    return isHeld || (hasShift && !_typed.contains(usbKey))
        ? null
        : ShortcutProblem.needsModifier;
  }

  /// `⌃⌥S` on a Mac and `Ctrl+Alt+S` elsewhere. [labels] is what the system says the
  /// keys are on the layout in use.
  String text(TargetPlatform system, [Map<int, String> labels = const {}]) {
    final caps = this.caps(system, labels);
    return caps.join(system == TargetPlatform.macOS ? '' : '+');
  }

  List<String> caps(
    TargetPlatform system, [
    Map<int, String> labels = const {},
  ]) => [
    for (final modifier in _order)
      if (modifiers.contains(modifier)) modifierName(modifier, system),
    labels[usbKey] ?? _names[usbKey] ?? '?',
  ];

  @override
  bool operator ==(Object other) =>
      other is Combination &&
      other.usbKey == usbKey &&
      setEquals(other.modifiers, modifiers);

  @override
  int get hashCode => Object.hash(usbKey, Object.hashAllUnordered(modifiers));
}

const _order = [
  ShortcutModifier.control,
  ShortcutModifier.alt,
  ShortcutModifier.shift,
  ShortcutModifier.meta,
];

String modifierName(ShortcutModifier modifier, TargetPlatform system) {
  final isMac = system == TargetPlatform.macOS;
  return switch (modifier) {
    ShortcutModifier.control => isMac ? '⌃' : 'Ctrl',
    ShortcutModifier.alt => isMac ? '⌥' : 'Alt',
    ShortcutModifier.shift => isMac ? '⇧' : 'Shift',
    ShortcutModifier.meta when isMac => '⌘',
    ShortcutModifier.meta => system == TargetPlatform.linux ? 'Super' : 'Win',
  };
}

ShortcutModifier? modifierOf(PhysicalKeyboardKey key) => switch (key) {
  PhysicalKeyboardKey.controlLeft ||
  PhysicalKeyboardKey.controlRight => ShortcutModifier.control,
  PhysicalKeyboardKey.altLeft ||
  PhysicalKeyboardKey.altRight => ShortcutModifier.alt,
  PhysicalKeyboardKey.shiftLeft ||
  PhysicalKeyboardKey.shiftRight => ShortcutModifier.shift,
  PhysicalKeyboardKey.metaLeft ||
  PhysicalKeyboardKey.metaRight => ShortcutModifier.meta,
  _ => null,
};

Map<int, String> _named(Map<PhysicalKeyboardKey, String> names) => {
  for (final MapEntry(:key, :value) in names.entries) key.usbHidUsage: value,
};

/// As on an American keyboard. Where another layout has something else, the system says
/// so.
final _typedNames = _named({
  PhysicalKeyboardKey.keyA: 'A',
  PhysicalKeyboardKey.keyB: 'B',
  PhysicalKeyboardKey.keyC: 'C',
  PhysicalKeyboardKey.keyD: 'D',
  PhysicalKeyboardKey.keyE: 'E',
  PhysicalKeyboardKey.keyF: 'F',
  PhysicalKeyboardKey.keyG: 'G',
  PhysicalKeyboardKey.keyH: 'H',
  PhysicalKeyboardKey.keyI: 'I',
  PhysicalKeyboardKey.keyJ: 'J',
  PhysicalKeyboardKey.keyK: 'K',
  PhysicalKeyboardKey.keyL: 'L',
  PhysicalKeyboardKey.keyM: 'M',
  PhysicalKeyboardKey.keyN: 'N',
  PhysicalKeyboardKey.keyO: 'O',
  PhysicalKeyboardKey.keyP: 'P',
  PhysicalKeyboardKey.keyQ: 'Q',
  PhysicalKeyboardKey.keyR: 'R',
  PhysicalKeyboardKey.keyS: 'S',
  PhysicalKeyboardKey.keyT: 'T',
  PhysicalKeyboardKey.keyU: 'U',
  PhysicalKeyboardKey.keyV: 'V',
  PhysicalKeyboardKey.keyW: 'W',
  PhysicalKeyboardKey.keyX: 'X',
  PhysicalKeyboardKey.keyY: 'Y',
  PhysicalKeyboardKey.keyZ: 'Z',
  PhysicalKeyboardKey.digit1: '1',
  PhysicalKeyboardKey.digit2: '2',
  PhysicalKeyboardKey.digit3: '3',
  PhysicalKeyboardKey.digit4: '4',
  PhysicalKeyboardKey.digit5: '5',
  PhysicalKeyboardKey.digit6: '6',
  PhysicalKeyboardKey.digit7: '7',
  PhysicalKeyboardKey.digit8: '8',
  PhysicalKeyboardKey.digit9: '9',
  PhysicalKeyboardKey.digit0: '0',
  PhysicalKeyboardKey.space: 'Space',
  PhysicalKeyboardKey.minus: '-',
  PhysicalKeyboardKey.equal: '=',
  PhysicalKeyboardKey.bracketLeft: '[',
  PhysicalKeyboardKey.bracketRight: ']',
  PhysicalKeyboardKey.backslash: r'\',
  PhysicalKeyboardKey.semicolon: ';',
  PhysicalKeyboardKey.quote: "'",
  PhysicalKeyboardKey.backquote: '`',
  PhysicalKeyboardKey.comma: ',',
  PhysicalKeyboardKey.period: '.',
  PhysicalKeyboardKey.slash: '/',
  PhysicalKeyboardKey.intlBackslash: r'\',
  PhysicalKeyboardKey.intlRo: r'\',
  PhysicalKeyboardKey.intlYen: '¥',
});

final _otherNames = _named({
  PhysicalKeyboardKey.enter: 'Enter',
  PhysicalKeyboardKey.escape: 'Esc',
  PhysicalKeyboardKey.backspace: 'Backspace',
  PhysicalKeyboardKey.tab: 'Tab',
  PhysicalKeyboardKey.capsLock: 'Caps Lock',
  PhysicalKeyboardKey.f1: 'F1',
  PhysicalKeyboardKey.f2: 'F2',
  PhysicalKeyboardKey.f3: 'F3',
  PhysicalKeyboardKey.f4: 'F4',
  PhysicalKeyboardKey.f5: 'F5',
  PhysicalKeyboardKey.f6: 'F6',
  PhysicalKeyboardKey.f7: 'F7',
  PhysicalKeyboardKey.f8: 'F8',
  PhysicalKeyboardKey.f9: 'F9',
  PhysicalKeyboardKey.f10: 'F10',
  PhysicalKeyboardKey.f11: 'F11',
  PhysicalKeyboardKey.f12: 'F12',
  PhysicalKeyboardKey.f13: 'F13',
  PhysicalKeyboardKey.f14: 'F14',
  PhysicalKeyboardKey.f15: 'F15',
  PhysicalKeyboardKey.f16: 'F16',
  PhysicalKeyboardKey.f17: 'F17',
  PhysicalKeyboardKey.f18: 'F18',
  PhysicalKeyboardKey.f19: 'F19',
  PhysicalKeyboardKey.f20: 'F20',
  PhysicalKeyboardKey.f21: 'F21',
  PhysicalKeyboardKey.f22: 'F22',
  PhysicalKeyboardKey.f23: 'F23',
  PhysicalKeyboardKey.f24: 'F24',
  PhysicalKeyboardKey.printScreen: 'Print Screen',
  PhysicalKeyboardKey.scrollLock: 'Scroll Lock',
  PhysicalKeyboardKey.pause: 'Pause',
  PhysicalKeyboardKey.insert: 'Insert',
  PhysicalKeyboardKey.home: 'Home',
  PhysicalKeyboardKey.pageUp: 'Page Up',
  PhysicalKeyboardKey.delete: 'Delete',
  PhysicalKeyboardKey.end: 'End',
  PhysicalKeyboardKey.pageDown: 'Page Down',
  PhysicalKeyboardKey.arrowRight: '→',
  PhysicalKeyboardKey.arrowLeft: '←',
  PhysicalKeyboardKey.arrowDown: '↓',
  PhysicalKeyboardKey.arrowUp: '↑',
  PhysicalKeyboardKey.contextMenu: 'Menu',
  PhysicalKeyboardKey.numLock: 'Num Lock',
  PhysicalKeyboardKey.numpadDivide: 'Num /',
  PhysicalKeyboardKey.numpadMultiply: 'Num *',
  PhysicalKeyboardKey.numpadSubtract: 'Num -',
  PhysicalKeyboardKey.numpadAdd: 'Num +',
  PhysicalKeyboardKey.numpadEnter: 'Num Enter',
  PhysicalKeyboardKey.numpad1: 'Num 1',
  PhysicalKeyboardKey.numpad2: 'Num 2',
  PhysicalKeyboardKey.numpad3: 'Num 3',
  PhysicalKeyboardKey.numpad4: 'Num 4',
  PhysicalKeyboardKey.numpad5: 'Num 5',
  PhysicalKeyboardKey.numpad6: 'Num 6',
  PhysicalKeyboardKey.numpad7: 'Num 7',
  PhysicalKeyboardKey.numpad8: 'Num 8',
  PhysicalKeyboardKey.numpad9: 'Num 9',
  PhysicalKeyboardKey.numpad0: 'Num 0',
  PhysicalKeyboardKey.numpadDecimal: 'Num .',
  PhysicalKeyboardKey.numpadEqual: 'Num =',
  PhysicalKeyboardKey.numpadComma: 'Num ,',
  PhysicalKeyboardKey.audioVolumeMute: 'Mute',
  PhysicalKeyboardKey.audioVolumeUp: 'Volume +',
  PhysicalKeyboardKey.audioVolumeDown: 'Volume -',
  PhysicalKeyboardKey.mediaTrackNext: 'Next Track',
  PhysicalKeyboardKey.mediaTrackPrevious: 'Previous Track',
  PhysicalKeyboardKey.mediaStop: 'Stop',
  PhysicalKeyboardKey.mediaPlayPause: 'Play',
});

final _typed = _typedNames.keys.toSet();
final _names = {..._typedNames, ..._otherNames};

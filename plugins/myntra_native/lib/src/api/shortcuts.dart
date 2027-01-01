import 'common.dart';

enum ShortcutModifier { control, alt, shift, meta }

/// [usbKey] is the place on the keyboard: USB HID page × 65536 + id. Wayland shows
/// the [description] in the system's own settings.
final class Shortcut {
  final String id;
  final int usbKey;
  final Set<ShortcutModifier> modifiers;
  final String description;
  final Runs runs;

  const Shortcut(
    this.id, {
    required this.usbKey,
    required this.modifiers,
    required this.description,
    this.runs = Runs.notifyOnly,
  });
}

enum ShortcutProblem {
  takenByApp,
  takenBySystem,
  keyNotUsable,
  needsModifier,
  desktopUnsupported,
  needsConsent,
  other,
}

typedef ShortcutResult = ({
  String id,
  ShortcutProblem? problem,
  int? osCode,
  String? shownAs,
});

abstract interface class GlobalShortcuts {
  /// The whole list each time, and an empty one lets go of everything.
  Future<List<ShortcutResult>> apply(List<Shortcut> wanted);

  /// The [Shortcut.id] of what was pressed.
  Stream<String> get presses;

  Future<ShortcutProblem?> check(Shortcut candidate);

  /// What the keys are called on the keyboard layout in use, by [Shortcut.usbKey].
  Future<Map<int, String>> keyLabels();
}

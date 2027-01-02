import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:myntra_native/myntra_native.dart';

import 'combination.dart';

enum ShortcutAction {
  view(Runs.toggleWindow),
  start(Runs.notifyOnly);

  const ShortcutAction(this.runs);

  final Runs runs;

  static ShortcutAction? of(Object? name) =>
      values.where((action) => action.name == name).firstOrNull;
}

/// What the settings keep as `hotKeyActions`. Older versions had more actions, and what
/// we do not know stays as it is, for the day somebody goes back to one of them.
@immutable
final class ShortcutSettings {
  const ShortcutSettings(this.combinations, {List<Object?> unknown = const []})
    : _unknown = unknown;

  /// For a program that has no settings yet. On many European keyboards AltGr types
  /// signs, and to Windows that is Control with Alt, so there is nothing to begin with.
  factory ShortcutSettings.usual(TargetPlatform system) {
    const modifiers = {ShortcutModifier.control, ShortcutModifier.alt};
    Combination of(PhysicalKeyboardKey key) =>
        Combination(key.usbHidUsage, modifiers);
    return ShortcutSettings({
      if (system != TargetPlatform.windows) ...{
        ShortcutAction.view: of(PhysicalKeyboardKey.keyV),
        ShortcutAction.start: of(PhysicalKeyboardKey.keyS),
      },
    });
  }

  /// An action without a key was cleared by the user and stays without one.
  factory ShortcutSettings.read(Object? stored) {
    final combinations = <ShortcutAction, Combination>{};
    final unknown = <Object?>[];
    for (final entry in stored is List ? stored : const <Object?>[]) {
      final action = entry is Map ? ShortcutAction.of(entry['action']) : null;
      if (entry is! Map || action == null) {
        unknown.add(entry);
        continue;
      }
      final combination = _read(entry);
      if (combination != null) {
        combinations.putIfAbsent(action, () => combination);
      }
    }
    return ShortcutSettings(combinations, unknown: unknown);
  }

  static Combination? _read(Map<Object?, Object?> entry) {
    final key = entry['key'];
    final names = entry['modifiers'];
    final modifiers = {
      for (final modifier in ShortcutModifier.values)
        if (names is List && names.contains(modifier.name)) modifier,
    };
    return key is int && modifiers.isNotEmpty
        ? Combination(key, modifiers)
        : null;
  }

  final Map<ShortcutAction, Combination> combinations;
  final List<Object?> _unknown;

  List<Object?> write() => [
    for (final action in ShortcutAction.values)
      {
        'action': action.name,
        'key': combinations[action]?.usbKey,
        'modifiers': [
          for (final modifier in ShortcutModifier.values)
            if (combinations[action]?.modifiers.contains(modifier) ?? false)
              modifier.name,
        ],
      },
    ..._unknown,
  ];

  /// The other action that has it now, and loses it when it is given to [action].
  ShortcutAction? ownerBeside(ShortcutAction action, Combination combination) =>
      combinations.keys
          .where((other) => other != action)
          .where((other) => combinations[other] == combination)
          .firstOrNull;

  ShortcutSettings give(ShortcutAction action, Combination? combination) =>
      ShortcutSettings({
        for (final MapEntry(:key, :value) in combinations.entries)
          if (key != action && value != combination) key: value,
        action: ?combination,
      }, unknown: _unknown);

  @override
  bool operator ==(Object other) =>
      other is ShortcutSettings &&
      mapEquals(other.combinations, combinations) &&
      listEquals(other._unknown, _unknown);

  @override
  int get hashCode => Object.hashAllUnordered([
    for (final MapEntry(:key, :value) in combinations.entries) (key, value),
  ]);
}

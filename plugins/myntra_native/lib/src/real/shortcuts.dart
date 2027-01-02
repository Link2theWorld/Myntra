import 'dart:async';

import '../api/shortcuts.dart';
import '../bridge/api/shortcuts.dart' as wire;
import 'wire.dart';

final class RealShortcuts implements GlobalShortcuts {
  final _presses = StreamController<String>.broadcast();
  late final _events = Tap(wire.shortcutPresses, (id) => _presses.add(id));
  Future<void> _last = Future.value();

  /// The bridge may carry out two calls in another order than they were made, and here
  /// the last list is the one that counts.
  Future<T> _inTurn<T>(Future<T> Function() call) {
    final answer = _last.then((_) => ask(call));
    _last = answer.then((_) {}, onError: (_) {});
    return answer;
  }

  @override
  Future<List<ShortcutResult>> apply(List<Shortcut> wanted) async {
    _events.open();
    final results = await _inTurn(
      () => wire.shortcutsApply(
        wanted: [for (final shortcut in wanted) shortcut.sealed],
      ),
    );
    return [
      for (final result in results)
        (
          id: result.id,
          problem: result.problem?.opened,
          osCode: result.osCode,
          shownAs: result.shownAs,
        ),
    ];
  }

  @override
  Stream<String> get presses => _presses.stream;

  @override
  Future<ShortcutProblem?> check(Shortcut candidate) async => (await _inTurn(
    () => wire.shortcutCheck(candidate: candidate.sealed),
  ))?.opened;

  @override
  Future<Map<int, String>> keyLabels() async => {
    for (final key in await ask(wire.shortcutKeyLabels)) key.usbKey: key.label,
  };
}

extension on wire.ShortcutProblem {
  ShortcutProblem get opened => ShortcutProblem.values.byName(name);
}

extension on Shortcut {
  wire.Shortcut get sealed => wire.Shortcut(
    id: id,
    usbKey: usbKey,
    modifiers: [
      for (final modifier in modifiers)
        wire.ShortcutModifier.values.byName(modifier.name),
    ],
    description: description,
    runs: runs.sealed,
  );
}

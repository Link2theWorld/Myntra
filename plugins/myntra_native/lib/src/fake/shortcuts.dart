import 'dart:async';

import '../api/common.dart';
import '../api/shortcuts.dart';
import 'part.dart';

final class FakeShortcuts extends FakePart implements GlobalShortcuts {
  final _presses = StreamController<String>.broadcast();

  /// What a [Shortcut.runs] does to the window before anybody is told.
  void Function(Runs runs)? runs;

  List<Shortcut> applied = const [];
  final Map<int, String> labels = {};

  final Map<int, ShortcutProblem> problems = {};

  /// By [Shortcut.id], where the desktop has the last word on the keys.
  final Map<String, String> shownAs = {};

  @override
  Future<List<ShortcutResult>> apply(List<Shortcut> wanted) =>
      act('apply ${wanted.map((shortcut) => shortcut.id).join(' ')}', () {
        applied = [
          for (final shortcut in wanted)
            if (!problems.containsKey(shortcut.usbKey)) shortcut,
        ];
        return [
          for (final shortcut in wanted)
            (
              id: shortcut.id,
              problem: problems[shortcut.usbKey],
              osCode: null,
              shownAs: shownAs[shortcut.id],
            ),
        ];
      });

  @override
  Stream<String> get presses => _presses.stream;

  @override
  Future<ShortcutProblem?> check(Shortcut candidate) =>
      act('check ${candidate.usbKey}', () => problems[candidate.usbKey]);

  @override
  Future<Map<int, String>> keyLabels() => act('keyLabels', () => labels);

  /// As a press of that key, which does nothing when it was not applied.
  void press(String id) {
    for (final shortcut in applied.where((shortcut) => shortcut.id == id)) {
      runs?.call(shortcut.runs);
      _presses.add(id);
    }
  }
}

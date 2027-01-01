import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/src/bridge/api/common.dart' as wire;
import 'package:myntra_native/src/bridge/api/shortcuts.dart' as wire;
import 'package:myntra_native/src/real/shortcuts.dart';
import 'package:myntra_native/testing.dart';

import 'contract/shortcuts.dart';
import 'support.dart';

void main() {
  final system = _Wire()..install();

  group('fake', () => shortcutsContract(_FakeRig.new));
  group('real', () => shortcutsContract(() => _RealRig(system)));

  test('a hotkey arrives whole, and labels by key', () async {
    final shortcuts = _RealRig(system).shortcuts;
    await shortcuts.apply(const [
      Shortcut(
        'window',
        usbKey: 7,
        modifiers: {ShortcutModifier.shift},
        description: 'Show',
        runs: Runs.toggleWindow,
      ),
    ]);
    expect(
      system.applied.single,
      isA<wire.Shortcut>()
          .having((it) => it.usbKey, 'key', 7)
          .having((it) => it.modifiers, 'modifiers', [
            wire.ShortcutModifier.shift,
          ])
          .having((it) => it.runs, 'runs', wire.Runs.toggleWindow),
    );
    expect(await shortcuts.keyLabels(), {7: 'D'});
  });
}

final class _FakeRig implements ShortcutsRig {
  @override
  final FakeShortcuts shortcuts = FakeShortcuts();

  @override
  void take(int usbKey) =>
      shortcuts.problems[usbKey] = ShortcutProblem.takenByApp;

  @override
  void press(String id) => shortcuts.press(id);
}

final class _RealRig implements ShortcutsRig {
  _RealRig(this._system) {
    _system.reset();
  }

  final _Wire _system;

  @override
  final GlobalShortcuts shortcuts = RealShortcuts();

  @override
  void take(int usbKey) => _system.taken.add(usbKey);

  @override
  void press(String id) => _system.press(id);
}

final class _Wire extends PlayedWire {
  final Set<int> taken = {};
  List<wire.Shortcut> applied = const [];
  late StreamController<String> _presses;

  void reset() {
    taken.clear();
    applied = const [];
    _presses = StreamController();
  }

  void press(String id) {
    if (applied.any((shortcut) => shortcut.id == id)) {
      _presses.add(id);
    }
  }

  wire.ShortcutProblem? _problem(wire.Shortcut shortcut) =>
      taken.contains(shortcut.usbKey) ? wire.ShortcutProblem.takenByApp : null;

  @override
  Stream<String> crateApiShortcutsShortcutPresses() => _presses.stream;

  @override
  Future<List<wire.ShortcutResult>> crateApiShortcutsShortcutsApply({
    required List<wire.Shortcut> wanted,
  }) async {
    applied = wanted;
    return [
      for (final shortcut in wanted)
        wire.ShortcutResult(id: shortcut.id, problem: _problem(shortcut)),
    ];
  }

  @override
  Future<wire.ShortcutProblem?> crateApiShortcutsShortcutCheck({
    required wire.Shortcut candidate,
  }) async => _problem(candidate);

  @override
  Future<List<wire.KeyLabel>> crateApiShortcutsShortcutKeyLabels() async =>
      const [wire.KeyLabel(usbKey: 7, label: 'D')];
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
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

  test('the last list counts, however slow the one before is', () async {
    final shortcuts = _RealRig(system).shortcuts;
    system.delays.addAll(const [Duration(milliseconds: 30), Duration.zero]);
    Shortcut shortcut(String id) => Shortcut(
      id,
      usbKey: 7,
      modifiers: const {ShortcutModifier.alt},
      description: id,
    );
    await Future.wait([
      shortcuts.apply([shortcut('before')]),
      shortcuts.apply([shortcut('after')]),
    ]);
    expect(system.applied.single.id, 'after');
  });

  /// What Flutter says was pressed has to be what the system is asked for later.
  test('every key is where Flutter finds it', () {
    final rows = _rows();
    expect(rows.length, greaterThan(110));
    for (final (:name, :usb, :mac, :scan, :linux) in rows) {
      final key = PhysicalKeyboardKey(usb);
      expect(kWindowsToPhysicalKey[scan], key, reason: name);
      // X11 counts from 8.
      expect(kLinuxToPhysicalKey[linux + 8], key, reason: name);
      if (mac != null) {
        expect(kMacOsToPhysicalKey[mac], key, reason: name);
      }
    }
    expect({
      for (final row in rows)
        if (row.mac == null &&
            kMacOsToPhysicalKey.containsValue(PhysicalKeyboardKey(row.usb)))
          row.name,
    }, _notOnMac);
  });
}

/// It never arrives there as a key.
const _notOnMac = {'CapsLock'};

typedef _Row = ({String name, int usb, int? mac, int scan, int linux});

List<_Row> _rows() {
  final source = File('rust/src/shortcuts/keys.rs').readAsStringSync();
  final pages = {
    for (final page in RegExp(
      r'const (\w+): u32 = (0x[0-9a-f_]+);',
    ).allMatches(source))
      page[1]!: int.parse(page[2]!.replaceAll('_', '')),
  };
  return [
    for (final row in RegExp(
      r'key\("(\w+)", (\w+) \| (0x\w+), (?:None|Some\((0x\w+)\)), (0x\w+), (\d+)\)',
    ).allMatches(source))
      (
        name: row[1]!,
        usb: pages[row[2]!]! | int.parse(row[3]!),
        mac: switch (row[4]) {
          null => null,
          final code => int.parse(code),
        },
        scan: int.parse(row[5]!),
        linux: int.parse(row[6]!),
      ),
  ];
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
  final List<Duration> delays = [];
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
    if (delays.isNotEmpty) {
      await Future<void>.delayed(delays.removeAt(0));
    }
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

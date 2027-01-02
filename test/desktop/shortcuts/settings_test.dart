import 'dart:convert';

import 'package:fl_clash/desktop/shortcuts/settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import 'support.dart';

const _view = ShortcutAction.view;
const _start = ShortcutAction.start;

ShortcutSettings _read(String stored) =>
    ShortcutSettings.read(jsonDecode(stored));

void main() {
  test('begins with two, and on Windows with none', () {
    for (final system in [TargetPlatform.macOS, TargetPlatform.linux]) {
      final usual = ShortcutSettings.usual(system);
      expect(usual.combinations, {_view: v, _start: s});
    }
    final windows = ShortcutSettings.usual(TargetPlatform.windows);
    expect(windows.combinations, isEmpty);
    expect(_view.runs, Runs.toggleWindow);
    expect(_start.runs, Runs.notifyOnly);
  });

  test('reads what the versions before have written', () {
    final settings = _read('''[
      {"action": "view", "key": 458777, "modifiers": ["control", "alt"]},
      {"action": "start", "key": 458774, "modifiers": ["alt", "control"]}
    ]''');
    expect(settings.combinations, {_view: v, _start: s});
    expect(PhysicalKeyboardKey.keyV.usbHidUsage, 458777);
  });

  test('one that nobody knows does not cost the others', () {
    for (final unknown in [
      '{"action": "proxy", "key": 458771, "modifiers": ["control"]}',
      '{"action": "mode", "key": null, "modifiers": []}',
      '{"key": 1}',
      '"something"',
      'null',
      '7',
    ]) {
      final stored =
          '[$unknown, '
          '{"action": "view", "key": 458777, "modifiers": ["control", "alt"]}]';
      final settings = _read(stored);
      expect(settings.combinations, {_view: v}, reason: unknown);
      expect(settings.write(), contains(equals(jsonDecode(unknown))));
      expect(ShortcutSettings.read(settings.write()), settings);
    }
  });

  test('what holds nothing down is left out', () {
    final settings = _read('''[
      {"action": "view", "key": 458777,
       "modifiers": ["capsLock", "fn", "control", "alt", "nonsense"]},
      {"action": "start", "key": 458774, "modifiers": ["fn"]}
    ]''');
    expect(settings.combinations, {_view: v});
  });

  test('a cleared one stays cleared', () {
    final cleared = ShortcutSettings.usual(
      TargetPlatform.macOS,
    ).give(_start, null);
    expect(cleared.combinations, {_view: v});
    expect(cleared.write(), [
      {
        'action': 'view',
        'key': 458777,
        'modifiers': ['control', 'alt'],
      },
      {'action': 'start', 'key': null, 'modifiers': <String>[]},
    ]);
    final again = ShortcutSettings.read(
      jsonDecode(jsonEncode(cleared.write())),
    );
    expect(again.combinations, {_view: v});
  });

  test('nothing stored is nothing set', () {
    for (final nothing in [null, 'text', <Object?>[], <String, Object?>{}]) {
      expect(ShortcutSettings.read(nothing).combinations, isEmpty);
    }
    for (final broken in [
      '[{"action": "view", "key": "458777", "modifiers": ["alt"]}]',
      '[{"action": "view", "key": 458777, "modifiers": "alt"}]',
      '[{"action": "view"}]',
    ]) {
      expect(_read(broken).combinations, isEmpty);
    }
  });

  test('the first of two for the same action counts', () {
    final settings = _read('''[
      {"action": "view", "key": null, "modifiers": []},
      {"action": "view", "key": 458777, "modifiers": ["control", "alt"]},
      {"action": "view", "key": 458774, "modifiers": ["control", "alt"]}
    ]''');
    expect(settings.combinations, {_view: v});
  });

  test('given to one it is taken from the other', () {
    final usual = ShortcutSettings.usual(TargetPlatform.macOS);
    expect(usual.ownerBeside(_start, v), _view);
    expect(usual.ownerBeside(_view, v), isNull);
    final f5 = combination(PhysicalKeyboardKey.f5);
    expect(usual.ownerBeside(_view, f5), isNull);
    expect(usual.give(_start, v).combinations, {_start: v});
    expect(usual.give(_view, f5).combinations, {_view: f5, _start: s});
  });

  test('the same settings are equal', () {
    final one = ShortcutSettings.usual(TargetPlatform.macOS);
    final other = ShortcutSettings.usual(TargetPlatform.linux);
    expect(one, other);
    expect(one.hashCode, other.hashCode);
    expect(one, isNot(other.give(_view, null)));
  });
}

import 'dart:io';

import 'package:fl_clash/desktop/shortcuts/combination.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import 'support.dart';

void main() {
  test('is written as the system writes it', () {
    final all = combination(PhysicalKeyboardKey.keyS, {
      meta,
      shift,
      alt,
      control,
    });
    expect(all.text(TargetPlatform.macOS), '⌃⌥⇧⌘S');
    expect(all.text(TargetPlatform.windows), 'Ctrl+Alt+Shift+Win+S');
    expect(all.text(TargetPlatform.linux), 'Ctrl+Alt+Shift+Super+S');
    expect(s.caps(TargetPlatform.windows), ['Ctrl', 'Alt', 'S']);
  });

  test('shows what is printed on the keyboard in use', () {
    final q = combination(PhysicalKeyboardKey.keyQ, {control});
    final french = {PhysicalKeyboardKey.keyQ.usbHidUsage: 'A'};
    expect(q.text(TargetPlatform.windows, french), 'Ctrl+A');
    expect(s.text(TargetPlatform.windows, french), 'Ctrl+Alt+S');
    expect(
      const Combination(7, {control}).text(TargetPlatform.windows),
      'Ctrl+?',
    );
  });

  test('the same keys are the same combination', () {
    expect(
      combination(PhysicalKeyboardKey.keyV, {alt, control}),
      combination(PhysicalKeyboardKey.keyV, {control, alt}),
    );
    expect({v, s, combination(PhysicalKeyboardKey.keyV)}, hasLength(2));
    expect(v, isNot(combination(PhysicalKeyboardKey.keyV, {control})));
  });

  test('a new one leaves the capital letters alone', () {
    ShortcutProblem? objection(
      PhysicalKeyboardKey key,
      Set<ShortcutModifier> held,
    ) => combination(key, held).objection;

    for (final key in [
      PhysicalKeyboardKey.keyA,
      PhysicalKeyboardKey.digit1,
      PhysicalKeyboardKey.slash,
      PhysicalKeyboardKey.intlYen,
      PhysicalKeyboardKey.space,
    ]) {
      expect(objection(key, {shift}), ShortcutProblem.needsModifier);
      expect(objection(key, {shift, control}), isNull);
      expect(objection(key, {alt}), isNull);
      expect(objection(key, {}), ShortcutProblem.needsModifier);
    }
    expect(objection(PhysicalKeyboardKey.f5, {shift}), isNull);
    expect(
      objection(PhysicalKeyboardKey.f5, {}),
      ShortcutProblem.needsModifier,
    );
  });

  test('a key that no system has as a hotkey is no choice', () {
    for (final key in [
      PhysicalKeyboardKey.shiftLeft,
      PhysicalKeyboardKey.fn,
      PhysicalKeyboardKey.brightnessUp,
    ]) {
      expect(combination(key).objection, ShortcutProblem.keyNotUsable);
    }
  });

  test('every key that a system can have has a name', () {
    final keys = File(
      'plugins/myntra_native/rust/src/shortcuts/keys.rs',
    ).readAsStringSync();
    final pages = {'KEYBOARD': 0x00070000, 'CONSUMER': 0x000c0000};
    final rows = RegExp(
      r'key\("(\w+)", (\w+) \| (0x\w+),',
    ).allMatches(keys).toList();
    expect(rows.length, greaterThan(110));
    for (final row in rows) {
      final usbKey = pages[row[2]]! | int.parse(row[3]!);
      final pressed = Combination(usbKey, const {control});
      expect(pressed.objection, isNull, reason: row[1]);
      expect(pressed.caps(TargetPlatform.linux).last, isNot('?'));
    }
  });

  test('left and right are the same modifier', () {
    final keys = {
      PhysicalKeyboardKey.controlLeft: control,
      PhysicalKeyboardKey.controlRight: control,
      PhysicalKeyboardKey.altLeft: alt,
      PhysicalKeyboardKey.altRight: alt,
      PhysicalKeyboardKey.shiftLeft: shift,
      PhysicalKeyboardKey.shiftRight: shift,
      PhysicalKeyboardKey.metaLeft: meta,
      PhysicalKeyboardKey.metaRight: meta,
      PhysicalKeyboardKey.capsLock: null,
      PhysicalKeyboardKey.fn: null,
    };
    for (final MapEntry(:key, :value) in keys.entries) {
      expect(modifierOf(key), value);
    }
  });
}

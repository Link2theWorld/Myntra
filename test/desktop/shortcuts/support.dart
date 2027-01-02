import 'package:fl_clash/desktop/shortcuts/combination.dart';
import 'package:flutter/services.dart';
import 'package:myntra_native/myntra_native.dart';

const control = ShortcutModifier.control;
const alt = ShortcutModifier.alt;
const shift = ShortcutModifier.shift;
const meta = ShortcutModifier.meta;

Combination combination(
  PhysicalKeyboardKey key, [
  Set<ShortcutModifier>? held,
]) => Combination(key.usbHidUsage, held ?? const {control, alt});

final v = combination(PhysicalKeyboardKey.keyV);
final s = combination(PhysicalKeyboardKey.keyS);

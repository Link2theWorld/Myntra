import 'package:fl_clash/desktop/shortcuts/combination.dart';
import 'package:fl_clash/desktop/shortcuts/recorder.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import 'support.dart';

const _control = PhysicalKeyboardKey.controlLeft;
const _alt = PhysicalKeyboardKey.altRight;
const _v = PhysicalKeyboardKey.keyV;
const _s = PhysicalKeyboardKey.keyS;
const _escape = PhysicalKeyboardKey.escape;

void main() {
  late ShortcutRecorder recorder;
  late int closed;

  setUp(() {
    closed = 0;
    recorder = ShortcutRecorder(onClose: () => closed++);
    addTearDown(recorder.dispose);
  });

  void down(PhysicalKeyboardKey key) => expect(
    recorder.handle(
      KeyDownEvent(
        physicalKey: key,
        logicalKey: LogicalKeyboardKey.keyA,
        timeStamp: Duration.zero,
      ),
    ),
    KeyEventResult.handled,
  );

  void repeat(PhysicalKeyboardKey key) => expect(
    recorder.handle(
      KeyRepeatEvent(
        physicalKey: key,
        logicalKey: LogicalKeyboardKey.keyA,
        timeStamp: Duration.zero,
      ),
    ),
    KeyEventResult.handled,
  );

  void up(PhysicalKeyboardKey key) => expect(
    recorder.handle(
      KeyUpEvent(
        physicalKey: key,
        logicalKey: LogicalKeyboardKey.keyA,
        timeStamp: Duration.zero,
      ),
    ),
    KeyEventResult.handled,
  );

  Combination? seen() => recorder.value.combination;
  Set<ShortcutModifier> held() => recorder.value.modifiers;

  test('shows what is held, and keeps what was pressed', () {
    down(_control);
    expect(held(), {control});
    expect(seen(), isNull);
    down(_alt);
    expect(held(), {control, alt});
    down(_v);
    expect(seen(), v);
    up(_v);
    up(_control);
    up(_alt);
    expect(seen(), v);
  });

  test('a modifier that is let go of again is gone', () {
    down(_control);
    down(_alt);
    up(_control);
    expect(held(), {alt});
    up(_alt);
    expect(recorder.value, const Recording());
  });

  test('a key that is held changes nothing', () {
    down(_control);
    down(_v);
    int changes = 0;
    recorder.addListener(() => changes++);
    for (int nth = 0; nth < 30; nth++) {
      repeat(_v);
      repeat(_control);
    }
    expect(changes, 0);
    expect(seen(), combination(_v, {control}));
  });

  test('the next one starts afresh', () {
    down(_control);
    down(_v);
    up(_v);
    up(_control);
    down(_alt);
    expect(seen(), isNull);
    expect(held(), {alt});
    down(_s);
    expect(seen(), combination(_s, {alt}));
  });

  test('another key with the same modifiers still held takes its place', () {
    down(_control);
    down(_v);
    up(_v);
    down(_s);
    up(_s);
    up(_control);
    expect(seen(), combination(_s, {control}));
  });

  test('a modifier that comes too late does not count', () {
    down(_control);
    down(_v);
    down(_alt);
    up(_v);
    expect(seen(), combination(_v, {control}));
  });

  test('caps lock and fn are not there', () {
    down(PhysicalKeyboardKey.capsLock);
    down(PhysicalKeyboardKey.fn);
    expect(recorder.value, const Recording());
    down(_control);
    down(_v);
    expect(seen(), combination(_v, {control}));
  });

  test('escape alone closes, and with others is a key', () {
    down(_control);
    down(_escape);
    expect(closed, 0);
    expect(seen(), combination(_escape, {control}));
    up(_escape);
    up(_control);
    down(_escape);
    expect(closed, 1);
    up(_escape);
    expect(closed, 1);
  });

  test('what was held when the window lost the keyboard is forgotten', () {
    down(_control);
    recorder.forget();
    expect(recorder.value, const Recording());
    down(_v);
    expect(seen(), combination(_v, {}));
    recorder.forget();
    expect(seen(), combination(_v, {}));
    expect(recorder.value.hashCode, recorder.value.hashCode);
  });
}

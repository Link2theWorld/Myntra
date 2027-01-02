import 'package:fl_clash/desktop/shortcuts/window_keys.dart';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The simulation knows no such key. The engine sends two messages for each event.
Future<void> _pressCyrillic(WidgetTester tester, KeyEventType type) {
  tester.platformDispatcher.onKeyData!(
    KeyData(
      timeStamp: Duration.zero,
      type: type,
      physical: PhysicalKeyboardKey.keyW.usbHidUsage,
      logical: 'ц'.codeUnitAt(0),
      character: null,
      synthesized: false,
    ),
  );
  return tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    SystemChannels.keyEvent.name,
    SystemChannels.keyEvent.codec.encodeMessage({
      'type': type == KeyEventType.down ? 'keydown' : 'keyup',
      'keymap': 'windows',
      'keyCode': 0x57,
      'scanCode': 0x11,
      'characterCodePoint': 0,
      'modifiers': 1 << 3,
    }),
    (_) {},
  );
}

void main() {
  late List<String> did;

  Future<void> show(WidgetTester tester, [Widget? home]) {
    did = [];
    return tester.pumpWidget(
      WindowKeys(
        onHide: () => did.add('hide'),
        onBack: () => did.add('back'),
        child: WidgetsApp(
          color: const Color(0xff000000),
          pageRouteBuilder: <T>(settings, builder) => PageRouteBuilder<T>(
            settings: settings,
            pageBuilder: (context, _, _) => builder(context),
          ),
          home: home ?? const SizedBox(),
        ),
      ),
    );
  }

  Future<void> press(
    WidgetTester tester,
    LogicalKeyboardKey held,
    LogicalKeyboardKey key, {
    PhysicalKeyboardKey? place,
  }) async {
    await tester.sendKeyDownEvent(held);
    await tester.sendKeyDownEvent(key, physicalKey: place);
    await tester.sendKeyRepeatEvent(key, physicalKey: place);
    await tester.sendKeyUpEvent(key, physicalKey: place);
    await tester.sendKeyUpEvent(held);
  }

  const control = LogicalKeyboardKey.controlLeft;
  const command = LogicalKeyboardKey.metaLeft;
  const w = LogicalKeyboardKey.keyW;
  const windows = TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.linux,
  });
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets('Control and W hides the window', (tester) async {
    await show(tester);
    await press(tester, control, w);
    expect(did, ['hide']);
    await press(tester, command, w);
    await press(tester, LogicalKeyboardKey.altLeft, w);
    expect(did, ['hide']);
  }, variant: windows);

  testWidgets('on a Mac it is Command', (tester) async {
    await show(tester);
    await press(tester, command, w);
    expect(did, ['hide']);
    await press(tester, control, w);
    expect(did, ['hide']);
  }, variant: mac);

  testWidgets('W is the letter, or the place without Latin letters', (
    tester,
  ) async {
    await show(tester);
    await press(tester, control, w, place: PhysicalKeyboardKey.keyZ);
    expect(did, ['hide']);
    await press(
      tester,
      control,
      LogicalKeyboardKey.keyZ,
      place: PhysicalKeyboardKey.keyW,
    );
    expect(did, ['hide']);
    await tester.sendKeyDownEvent(control);
    for (final type in [KeyEventType.down, KeyEventType.up]) {
      await _pressCyrillic(tester, type);
    }
    await tester.sendKeyUpEvent(control);
    expect(did, ['hide', 'hide']);
  }, variant: windows);

  testWidgets('Escape goes back once', (tester) async {
    await show(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(did, ['back']);
    await press(tester, control, LogicalKeyboardKey.escape);
    expect(did, ['back']);
  });

  testWidgets('a dialog closes first', (tester) async {
    await show(
      tester,
      Builder(
        builder: (context) => GestureDetector(
          onTap: () => showGeneralDialog<void>(
            context: context,
            barrierDismissible: true,
            barrierLabel: 'Close',
            pageBuilder: (_, _, _) =>
                const Focus(autofocus: true, child: Text('Hello')),
          ),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsNothing);
    expect(did, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(did, ['back']);
  });

  testWidgets('whoever takes every key gets these too', (tester) async {
    await show(
      tester,
      Focus(
        autofocus: true,
        onKeyEvent: (_, _) => KeyEventResult.handled,
        child: const SizedBox(),
      ),
    );
    await tester.pump();
    await press(tester, control, w);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(did, isEmpty);
  }, variant: windows);

  testWidgets('afterwards they do nothing', (tester) async {
    await show(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(did, isEmpty);
  });
}

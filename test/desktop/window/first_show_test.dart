import 'package:fl_clash/desktop/window/first_show.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/testing.dart';

void main() {
  test('only the start at login is silent, and an update as it was', () {
    bool hidden(bool atLogin, bool silentLaunch, bool relaunchHidden) =>
        startsHidden(
          atLogin: atLogin,
          silentLaunch: silentLaunch,
          relaunchHidden: relaunchHidden,
        );
    expect(hidden(true, true, false), isTrue);
    expect(hidden(true, false, false), isFalse);
    expect(hidden(false, true, false), isFalse);
    expect(hidden(false, false, true), isTrue);
  });

  testWidgets('waits for a picture, and not for ever', (tester) async {
    final window = FakeWindow();
    final shown = showFirst(window, isHidden: false);
    await tester.pumpWidget(const SizedBox());
    expect(window.calls, isEmpty);
    await tester.pump(const Duration(seconds: 2));
    await shown;
    expect(window.calls, ['show']);
  });

  testWidgets('a hidden start never shows it', (tester) async {
    final window = FakeWindow();
    await showFirst(window, isHidden: true);
    expect(window.calls, ['hide']);
    expect(window.snapshot.visible, isFalse);
  });
}

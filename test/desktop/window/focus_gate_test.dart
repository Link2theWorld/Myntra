import 'package:fl_clash/desktop/window/focus_gate.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/testing.dart';

void main() {
  late FakeWindow window;
  late List<FocusNode> fields;

  setUp(() {
    window = FakeWindow()..appear();
    fields = [FocusNode(), FocusNode()];
  });

  tearDown(() {
    for (final field in fields) {
      field.dispose();
    }
  });

  Widget page({int count = 2}) => Directionality(
    textDirection: TextDirection.ltr,
    child: WindowFocusGate(
      window: window,
      child: FocusScope(
        child: Column(
          children: [
            for (final field in fields.take(count))
              Focus(focusNode: field, child: const SizedBox()),
          ],
        ),
      ),
    ),
  );

  testWidgets('a field gets the keyboard back with the window', (tester) async {
    await tester.pumpWidget(page());
    fields[1].requestFocus();
    await tester.pump();
    expect(fields[1].hasPrimaryFocus, isTrue);

    window.change(visible: false);
    await tester.pumpAndSettle();
    expect(fields[1].hasFocus, isFalse);
    fields[0].requestFocus();
    await tester.pumpAndSettle();
    expect(fields[0].hasFocus, isFalse, reason: 'the window is hidden');

    window.change(visible: true);
    await tester.pumpAndSettle();
    expect(fields[1].hasPrimaryFocus, isTrue);
  });

  testWidgets('whoever takes it meanwhile keeps it', (tester) async {
    await tester.pumpWidget(page());
    fields[1].requestFocus();
    await tester.pump();
    window.change(visible: false);
    await tester.pumpAndSettle();
    window.change(visible: true);
    await tester.idle();
    fields[0].requestFocus();
    await tester.pumpAndSettle();
    expect(fields[0].hasPrimaryFocus, isTrue);
  });

  testWidgets('a field that is gone is left alone', (tester) async {
    await tester.pumpWidget(page());
    fields[1].requestFocus();
    await tester.pump();
    window.change(visible: false);
    await tester.pumpWidget(page(count: 1));
    window.change(visible: true);
    await tester.pumpAndSettle();
    expect(fields[1].hasFocus, isFalse);
    expect(tester.takeException(), isNull);
  });
}

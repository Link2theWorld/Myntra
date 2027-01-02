import 'package:fl_clash/desktop/window/title_bar.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/testing.dart';

const _color = Color(0xFFFF0000);

PageRoute<T> _route<T>(RouteSettings settings, WidgetBuilder builder) =>
    PageRouteBuilder<T>(
      settings: settings,
      pageBuilder: (context, _, _) => builder(context),
    );

void main() {
  late FakeWindow window;

  setUp(() => window = FakeWindow());

  Widget bar({
    double left = 100,
    double height = 40,
    List<Widget> more = const [],
  }) => WidgetsApp(
    color: _color,
    pageRouteBuilder: _route,
    builder: (_, child) =>
        TitleBarScope(window: window, height: height, child: child!),
    home: Stack(
      children: [
        Positioned(
          left: left,
          top: 5,
          width: 30,
          height: 30,
          child: const TitleBarHole(child: ColoredBox(color: _color)),
        ),
        const Positioned(
          left: 400,
          top: 0,
          width: 46,
          height: 40,
          child: TitleBarMaximizeButton(child: SizedBox.expand()),
        ),
        ...more,
      ],
    ),
  );

  testWidgets('tells what moves the window and what does not', (tester) async {
    await tester.pumpWidget(bar());
    final shape = window.titleBar!;
    expect(shape.height, 40);
    expect(shape.holes, [const Rect.fromLTWH(100, 5, 30, 30)]);
    expect(shape.maximizeButton, const Rect.fromLTWH(400, 0, 46, 40));
  });

  testWidgets('tells a change once and nothing while all stands still', (
    tester,
  ) async {
    await tester.pumpWidget(bar());
    window.calls.clear();
    await tester.pumpWidget(bar(left: 200));
    expect(window.titleBar!.holes, [const Rect.fromLTWH(200, 5, 30, 30)]);
    await tester.pumpWidget(bar(left: 200));
    await tester.pump(const Duration(seconds: 1));
    expect(window.calls, ['setTitleBar']);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('leaves out what is not in the bar', (tester) async {
    await tester.pumpWidget(
      bar(
        more: const [
          Positioned(
            left: 10,
            top: 40,
            child: TitleBarHole(child: SizedBox.square(dimension: 20)),
          ),
          Positioned(
            left: 10,
            top: 0,
            child: TitleBarHole(child: SizedBox(width: 20)),
          ),
          Positioned(
            left: 10,
            top: 0,
            child: Offstage(
              child: TitleBarHole(child: SizedBox.square(dimension: 20)),
            ),
          ),
        ],
      ),
    );
    expect(window.titleBar!.holes, hasLength(1));
  });

  testWidgets('a menu over the bar takes its presses', (tester) async {
    await tester.pumpWidget(bar());
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      RawDialogRoute<void>(
        pageBuilder: (_, _, _) => const Align(
          alignment: Alignment.topLeft,
          child: TitleBarHole(child: SizedBox(width: 200, height: 300)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      window.titleBar!.holes,
      contains(const Rect.fromLTWH(0, 0, 200, 300)),
    );
    navigator.pop();
    await tester.pumpAndSettle();
    expect(window.titleBar!.holes, hasLength(1));
  });

  testWidgets('the buttons of a page that another covers do not count', (
    tester,
  ) async {
    await tester.pumpWidget(bar());
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.push(
      _route<void>(const RouteSettings(), (_) => const SizedBox.expand()),
    );
    await tester.pumpAndSettle();
    expect(window.titleBar!.holes, isEmpty);
    expect(window.titleBar!.maximizeButton, isNull);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(window.titleBar!.holes, hasLength(1));
    expect(window.titleBar!.maximizeButton, isNotNull);
  });
}

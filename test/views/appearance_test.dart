import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/views/appearance.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/test_app.dart';

const _system = 'Follow system';
const _light = 'Light';
const _dark = 'Dark';

void main() {
  late ProviderContainer container;

  ThemeProps saved() => container.read(themeSettingProvider);

  Future<void> open(
    WidgetTester tester, {
    TextScale textScale = const TextScale(),
  }) async {
    container = ProviderContainer(
      overrides: [
        themeSettingProvider.overrideWithBuild(
          (_, _) => defaultThemeProps.copyWith(textScale: textScale),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(locale: Locale('en'), child: AppearanceView()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder row(String label) => find.ancestor(
    of: find.text(label),
    matching: find.byType(DecorationListItem),
  );

  void expectChecked(String label) {
    expect(find.byType(SelectionCheck), findsOneWidget);
    expect(
      find.descendant(of: row(label), matching: find.byType(SelectionCheck)),
      findsOneWidget,
    );
  }

  Slider slider(WidgetTester tester) => tester.widget(find.byType(Slider));

  double previewScale(WidgetTester tester) => tester
      .widget<Text>(find.text(currentAppLocalizations.textScalePreview))
      .textScaler!
      .scale(1);

  Offset at(WidgetTester tester, double scale) {
    final track = tester.getRect(find.byType(Slider));
    final along = (scale - minTextScale) / (maxTextScale - minTextScale);
    return Offset(track.left + track.width * along, track.center.dy);
  }

  testWidgets('follows the system until light or dark is picked', (
    tester,
  ) async {
    await open(tester);
    expectChecked(_system);

    await tester.tap(find.text(_dark));
    await tester.pumpAndSettle();
    expect(saved().themeMode, ThemeMode.dark);
    expectChecked(_dark);

    await tester.tap(find.text(_light));
    await tester.pumpAndSettle();
    expect(saved().themeMode, ThemeMode.light);
    expectChecked(_light);

    await tester.tap(find.text(_system));
    await tester.pumpAndSettle();
    expect(saved(), defaultThemeProps);
  });

  testWidgets('says which mode is picked to a screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);

    expect(
      tester.getSemantics(row(_system)),
      isSemantics(
        label: _system,
        hasCheckedState: true,
        isChecked: true,
        isInMutuallyExclusiveGroup: true,
        hasTapAction: true,
      ),
    );
    expect(
      tester.getSemantics(row(_dark)),
      isSemantics(label: _dark, hasCheckedState: true, isChecked: false),
    );
    semantics.dispose();
  });

  testWidgets('the size stands at the system one until turned on', (
    tester,
  ) async {
    await open(tester, textScale: const TextScale(scale: 1.25));

    expect(slider(tester).onChanged, isNull);
    expect(slider(tester).value, 1);
    await tester.tapAt(at(tester, 1.4));
    await tester.pumpAndSettle();
    expect(saved().textScale, const TextScale(scale: 1.25));

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(saved().textScale, const TextScale(enable: true, scale: 1.25));
    expect(slider(tester).value, 1.25);
    expect(previewScale(tester), 1.25);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(saved().textScale, const TextScale(scale: 1.25));
    expect(previewScale(tester), 1);
  });

  testWidgets('dragging changes the preview, letting go the app', (
    tester,
  ) async {
    await open(tester, textScale: const TextScale(enable: true));

    final finger = await tester.startGesture(at(tester, 1));
    await finger.moveTo(at(tester, 1.2));
    await tester.pump();
    await finger.moveTo(at(tester, 1.31));
    await tester.pump();
    expect(previewScale(tester), closeTo(1.3, 1e-9));
    expect(saved().textScale.scale, 1);

    await finger.up();
    await tester.pumpAndSettle();
    expect(saved().textScale, const TextScale(enable: true, scale: 1.3));
    expect(previewScale(tester), 1.3);
  });

  testWidgets('the arrow keys move the size by five percent', (tester) async {
    await open(tester, textScale: const TextScale(enable: true));
    Focus.of(
      tester.element(
        find.descendant(
          of: find.byType(Slider),
          matching: find.byType(CustomPaint),
        ),
      ),
    ).requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(saved().textScale.scale, 1.05);

    for (var i = 0; i < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
    }
    expect(saved().textScale.scale, 0.95);
  });

  testWidgets('a size saved between two steps or out of range still shows', (
    tester,
  ) async {
    await open(tester, textScale: const TextScale(enable: true, scale: 1.137));
    expect(previewScale(tester), 1.137);
    expect(saved().textScale.scale, 1.137);

    container
        .read(themeSettingProvider.notifier)
        .update(
          (state) => state.copyWith(
            textScale: const TextScale(enable: true, scale: 3),
          ),
        );
    await tester.pumpAndSettle();
    expect(previewScale(tester), maxTextScale);
  });
}

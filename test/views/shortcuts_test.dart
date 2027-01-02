import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/keyboard.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/manager/hotkey_manager.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/shortcuts.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:rust_api/rust_api.dart';

import '../helpers/test_app.dart';

const _view = 'Show or hide the window';
const _start = 'Connect and disconnect';
const _press = 'Press the new keys';
const _unset = 'Not set';
const _refused = "The system didn't allow these keys. Try others";

final _labels = ShortcutLabels.host();

HotKeyAction _bind(
  HotAction action,
  PhysicalKeyboardKey key, [
  Set<KeyboardModifier> modifiers = const {
    KeyboardModifier.control,
    KeyboardModifier.alt,
  },
]) => HotKeyAction(action: action, key: key.usbHidUsage, modifiers: modifiers);

final _viewOnV = _bind(HotAction.view, PhysicalKeyboardKey.keyV);
final _startOnS = _bind(HotAction.start, PhysicalKeyboardKey.keyS);

class _Page {
  _Page(this.tester, this.container, this.registered);

  final WidgetTester tester;
  final ProviderContainer container;
  final List<List<HotKeySpec>> registered;

  List<HotKeyAction> get saved => container.read(hotKeyActionsProvider);

  bool get isRecording => container.read(hotKeyRecordingProvider);

  Finder row(String title) => find.ancestor(
    of: find.text(title),
    matching: find.byType(DecorationListItem),
  );

  Finder within(String title, Finder matching) =>
      find.descendant(of: row(title), matching: matching);

  Future<void> tap(String title) async {
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
  }

  Future<void> tapCross(String title) async {
    await tester.tap(within(title, find.byType(IconButton)));
    await tester.pumpAndSettle();
  }

  Future<void> press(
    LogicalKeyboardKey key, [
    List<LogicalKeyboardKey> modifiers = const [],
  ]) async {
    for (final modifier in modifiers) {
      await tester.sendKeyDownEvent(modifier);
    }
    await tester.sendKeyEvent(key);
    for (final modifier in modifiers) {
      await tester.sendKeyUpEvent(modifier);
    }
    await tester.pumpAndSettle();
  }
}

Future<_Page> _pump(
  WidgetTester tester, {
  List<HotKeyAction>? bound,
  Set<int> refusedKeys = const {},
  Locale locale = const Locale('en'),
}) async {
  final registered = <List<HotKeySpec>>[];
  final container = ProviderContainer(
    overrides: [
      hotKeyActionsProvider.overrideWithBuild(
        (_, _) => bound ?? [_viewOnV, _startOnS],
      ),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        locale: locale,
        child: HotKeyManager(
          registerHotKeys: ({required specs}) {
            registered.add(specs);
            return [
              for (final spec in specs)
                if (refusedKeys.contains(spec.key))
                  HotKeyFailure(id: spec.id, reason: 'in use'),
            ];
          },
          hotKeyEventSource: () => const Stream<int>.empty(),
          child: const ShortcutsView(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return _Page(tester, container, registered);
}

const _ctrlAlt = [LogicalKeyboardKey.controlLeft, LogicalKeyboardKey.altLeft];

void main() {
  testWidgets('shows the two actions with their keys', (tester) async {
    final page = await _pump(tester, bound: [_viewOnV]);

    expect(find.byType(DecorationListItem), findsNWidgets(2));
    for (final part in _labels.parts(_viewOnV.modifiers, _viewOnV.key!)) {
      expect(page.within(_view, find.text(part)), findsOneWidget);
    }
    expect(page.within(_start, find.text(_unset)), findsOneWidget);
    expect(page.within(_start, find.byType(IconButton)), findsNothing);
  });

  testWidgets('saves the keys as soon as they are pressed', (tester) async {
    final page = await _pump(tester);

    await page.tap(_start);
    expect(page.within(_start, find.text(_press)), findsOneWidget);
    expect(page.isRecording, isTrue);
    expect(page.registered.last, isEmpty, reason: 'the keys reach the page');

    await page.press(LogicalKeyboardKey.keyK, _ctrlAlt);

    expect(page.isRecording, isFalse);
    expect(find.text(_press), findsNothing);
    expect(page.saved, [
      _viewOnV,
      _bind(HotAction.start, PhysicalKeyboardKey.keyK),
    ]);
    expect(page.registered.last, hasLength(2));
    expect(page.within(_start, find.text('K')), findsOneWidget);
  });

  testWidgets('shows what is held until a key completes it', (tester) async {
    final page = await _pump(tester);
    await page.tap(_view);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(
      page.within(_view, find.text(_labels.modifier(KeyboardModifier.control))),
      findsOneWidget,
    );
    expect(find.text(_press), findsNothing);

    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(find.text(_press), findsOneWidget);
    expect(page.saved, [_viewOnV, _startOnS]);
  });

  testWidgets('a key held from before is not taken', (tester) async {
    final page = await _pump(tester);
    await page.tap(_view);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();

    expect(page.isRecording, isTrue);
    expect(page.saved, [_viewOnV, _startOnS]);
  });

  testWidgets('keys the other action has are refused and asked for again', (
    tester,
  ) async {
    final page = await _pump(tester);
    await page.tap(_start);

    await page.press(LogicalKeyboardKey.keyV, _ctrlAlt);
    expect(
      page.within(_start, find.text('Already used for “$_view”')),
      findsOneWidget,
    );
    expect(page.saved, [_viewOnV, _startOnS]);

    await page.press(LogicalKeyboardKey.keyK, _ctrlAlt);
    expect(find.textContaining('Already used'), findsNothing);
    expect(page.saved.last, _bind(HotAction.start, PhysicalKeyboardKey.keyK));
  });

  testWidgets('a letter with nothing or Shift alone is not taken', (
    tester,
  ) async {
    final page = await _pump(tester);
    await page.tap(_view);

    for (final modifiers in [
      const <LogicalKeyboardKey>[],
      const [LogicalKeyboardKey.shiftLeft],
    ]) {
      await page.press(LogicalKeyboardKey.keyA, modifiers);
      expect(
        page.within(
          _view,
          find.textContaining(_labels.modifier(KeyboardModifier.meta)),
        ),
        findsOneWidget,
      );
      expect(page.isRecording, isTrue);
    }
    expect(page.saved, [_viewOnV, _startOnS]);
  });

  testWidgets('keys the system refuses give way to the former ones', (
    tester,
  ) async {
    final page = await _pump(
      tester,
      refusedKeys: {PhysicalKeyboardKey.keyK.usbHidUsage},
    );
    await page.tap(_view);
    await page.press(LogicalKeyboardKey.keyK, _ctrlAlt);

    expect(page.saved, unorderedEquals([_viewOnV, _startOnS]));
    expect(page.registered.last, hasLength(2));
    expect(page.within(_view, find.text('V')), findsOneWidget);
    expect(page.within(_view, find.text(_refused)), findsOneWidget);
    expect(page.within(_start, find.text(_refused)), findsNothing);

    await page.tap(_view);
    expect(find.text(_refused), findsNothing);
  });

  testWidgets('refused keys leave an action without any as it was', (
    tester,
  ) async {
    final page = await _pump(
      tester,
      bound: [],
      refusedKeys: {PhysicalKeyboardKey.keyK.usbHidUsage},
    );
    await page.tap(_view);
    await page.press(LogicalKeyboardKey.keyK, _ctrlAlt);

    expect(page.saved, isEmpty);
    expect(page.within(_view, find.text(_unset)), findsOneWidget);
  });

  testWidgets('tells of keys another app took before', (tester) async {
    final page = await _pump(
      tester,
      refusedKeys: {PhysicalKeyboardKey.keyS.usbHidUsage},
    );

    expect(page.within(_start, find.text(_refused)), findsOneWidget);
    expect(page.within(_view, find.text(_refused)), findsNothing);
  });

  testWidgets('the cross clears the keys', (tester) async {
    final page = await _pump(tester);

    await page.tapCross(_view);

    expect(page.saved, [_startOnS]);
    expect(page.within(_view, find.text(_unset)), findsOneWidget);
    expect(page.registered.last, hasLength(1));
  });

  group('in a narrow window the cross of many keys stays in reach', () {
    final many = _bind(HotAction.view, PhysicalKeyboardKey.pageDown, const {
      KeyboardModifier.control,
      KeyboardModifier.alt,
      KeyboardModifier.shift,
      KeyboardModifier.meta,
    });
    for (final locale in AppLocalizations.supportedLocales) {
      for (final textScale in [1.0, maxTextScale]) {
        testWidgets('in $locale at $textScale', (tester) async {
          tester.view
            ..physicalSize = const Size(380, 600)
            ..devicePixelRatio = 1;
          tester.platformDispatcher.textScaleFactorTestValue = textScale;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final page = await _pump(tester, bound: [many], locale: locale);

          final row = find.byType(DecorationListItem).first;
          for (final part in _labels.parts(many.modifiers, many.key!)) {
            expect(
              tester
                  .getRect(row)
                  .contains(
                    tester.getCenter(
                      find.descendant(of: row, matching: find.text(part)),
                    ),
                  ),
              isTrue,
            );
          }
          await tester.tap(
            find.descendant(of: row, matching: find.byType(IconButton)),
          );
          await tester.pumpAndSettle();
          expect(page.saved, isEmpty);
        });
      }
    }
  });

  group('leaves the keys as they were', () {
    for (final (how, leave) in <(String, Future<void> Function(_Page page))>[
      ('on Escape', (page) => page.press(LogicalKeyboardKey.escape)),
      ('on the cross', (page) => page.tapCross(_view)),
      ('on a second tap', (page) => page.tap(_view)),
      (
        'on a tap elsewhere',
        (page) async {
          await page.tester.tapAt(const Offset(400, 500));
          await page.tester.pumpAndSettle();
        },
      ),
      (
        'once another window is in front',
        (page) async {
          page.tester.binding
            ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
            ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          await page.tester.pumpAndSettle();
        },
      ),
    ]) {
      testWidgets(how, (tester) async {
        final page = await _pump(tester);
        await page.tap(_view);
        expect(page.isRecording, isTrue);

        await leave(page);

        expect(page.isRecording, isFalse);
        expect(find.text(_press), findsNothing);
        expect(find.byType(ShortcutsView), findsOneWidget);
        expect(page.saved, [_viewOnV, _startOnS]);
        expect(page.registered.last, hasLength(2));
      }, variant: TargetPlatformVariant.desktop());
    }

    testWidgets('when the page closes', (tester) async {
      final page = await _pump(tester);
      await page.tap(_view);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: page.container,
          child: const SizedBox(),
        ),
      );
      await tester.pumpAndSettle();

      expect(page.isRecording, isFalse);
      expect(page.saved, [_viewOnV, _startOnS]);
    });
  });

  testWidgets('a tap on the other action moves to it', (tester) async {
    final page = await _pump(tester);
    await page.tap(_view);
    await page.tap(_start);

    expect(page.within(_start, find.text(_press)), findsOneWidget);
    expect(page.within(_view, find.text(_press)), findsNothing);
    expect(page.isRecording, isTrue);

    await page.press(LogicalKeyboardKey.keyK, _ctrlAlt);
    expect(
      page.container.read(getHotKeyActionProvider(HotAction.start)),
      _bind(HotAction.start, PhysicalKeyboardKey.keyK),
    );
  });

  testWidgets('works from the keyboard alone', (tester) async {
    final page = await _pump(tester);
    await page.press(LogicalKeyboardKey.tab);

    for (var i = 0; i < 2; i++) {
      await page.press(LogicalKeyboardKey.enter);
      expect(page.within(_view, find.text(_press)), findsOneWidget);
      await page.press(LogicalKeyboardKey.escape);
      expect(page.isRecording, isFalse);
    }
  });

  testWidgets('each action has its own glyph', (tester) async {
    final page = await _pump(tester);
    for (final (title, glyph) in [
      (_view, AppGlyphs.eye),
      (_start, AppGlyphs.power),
    ]) {
      expect(
        page.within(
          title,
          find.byWidgetPredicate(
            (widget) => widget is GlyphIcon && widget.glyph == glyph,
          ),
        ),
        findsOneWidget,
      );
    }
  });
}

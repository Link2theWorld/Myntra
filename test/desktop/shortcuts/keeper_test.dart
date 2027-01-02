import 'package:fl_clash/desktop/shortcuts/keeper.dart';
import 'package:fl_clash/desktop/shortcuts/settings.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

import 'support.dart';

const _view = ShortcutAction.view;
const _start = ShortcutAction.start;
const _fine = (problem: null, shownAs: null);

void main() {
  late FakeShortcuts shortcuts;
  late List<ShortcutAction> pressed;
  late List<Object> failures;
  final usual = ShortcutSettings.usual(TargetPlatform.macOS);

  ShortcutKeeper keep(FakeShortcuts system) {
    shortcuts = system;
    pressed = [];
    failures = [];
    final keeper = ShortcutKeeper(
      system,
      describe: (action) => 'To ${action.name}',
      onPress: pressed.add,
      onFailure: (error, _) => failures.add(error),
    );
    return keeper;
  }

  test('the settings become hotkeys, and presses actions', () async {
    final keeper = keep(FakeShortcuts());
    addTearDown(keeper.dispose);
    await keeper.update(usual);
    final view = shortcuts.applied.first;
    expect((view.id, view.usbKey), ('view', v.usbKey));
    expect(view.modifiers, {control, alt});
    expect(view.description, 'To view');
    expect(view.runs, Runs.toggleWindow);
    expect(keeper.value, {_view: _fine, _start: _fine});
    shortcuts
      ..press('start')
      ..press('view');
    await pumpEventQueue();
    expect(pressed, [_start, _view]);
    expect(keeper.isUpToTheSystem, isFalse);
  });

  test('the same settings are not asked for again', () async {
    final keeper = keep(FakeShortcuts());
    addTearDown(keeper.dispose);
    await keeper.update(const ShortcutSettings({}));
    expect(shortcuts.calls, isEmpty);
    await keeper.update(usual);
    await keeper.update(ShortcutSettings.usual(TargetPlatform.linux));
    expect(shortcuts.calls, ['apply view start']);
  });

  test('one that is taken says so until it is free', () async {
    final keeper = keep(FakeShortcuts());
    addTearDown(keeper.dispose);
    shortcuts.problems[v.usbKey] = ShortcutProblem.takenByApp;
    await keeper.update(usual);
    expect(keeper.value[_view]?.problem, ShortcutProblem.takenByApp);
    expect(keeper.value[_start], _fine);
    shortcuts.problems.clear();
    await keeper.retry();
    expect(keeper.value, {_view: _fine, _start: _fine});
  });

  test('while one is recorded there are none, and then all again', () async {
    final keeper = keep(FakeShortcuts());
    addTearDown(keeper.dispose);
    await keeper.update(usual);
    await keeper.pause();
    expect(shortcuts.applied, isEmpty);
    expect(keeper.value, {_view: _fine, _start: _fine});
    await keeper.retry();
    await keeper.update(usual.give(_start, null));
    expect(shortcuts.applied, isEmpty);
    await keeper.resume();
    expect(shortcuts.applied.single.id, 'view');
    expect(keeper.value, {_view: _fine});
  });

  test('a press on its way when the recording began is not one', () async {
    final keeper = keep(FakeShortcuts());
    addTearDown(keeper.dispose);
    await keeper.update(usual);
    shortcuts.press('view');
    final paused = keeper.pause();
    await paused;
    await pumpEventQueue();
    expect(pressed, isEmpty);
  });

  test('nor is one of a hotkey that was cleared meanwhile', () async {
    final keeper = keep(FakeShortcuts());
    addTearDown(keeper.dispose);
    await keeper.update(usual);
    shortcuts
      ..press('start')
      ..press('view');
    final cleared = keeper.update(usual.give(_start, null));
    await cleared;
    await pumpEventQueue();
    expect(pressed, [_view]);
  });

  test('of many changes at once the last one counts', () async {
    final keeper = keep(FakeShortcuts());
    addTearDown(keeper.dispose);
    shortcuts.delay = const Duration(milliseconds: 20);
    final changes = [
      for (final key in [
        PhysicalKeyboardKey.f1,
        PhysicalKeyboardKey.f2,
        PhysicalKeyboardKey.f3,
      ])
        keeper.update(usual.give(_view, combination(key))),
    ];
    await Future.wait(changes);
    expect(shortcuts.calls, hasLength(2));
    final view = shortcuts.applied.singleWhere((it) => it.id == 'view');
    expect(view.usbKey, PhysicalKeyboardKey.f3.usbHidUsage);
  });

  test('a failure is told, and the next time it is tried again', () async {
    final keeper = keep(FakeShortcuts());
    addTearDown(keeper.dispose);
    shortcuts.failNext();
    await keeper.update(usual);
    expect(failures.single, isA<NativeFailure>());
    expect(keeper.value, isEmpty);
    await keeper.retry();
    expect(keeper.value, {_view: _fine, _start: _fine});
  });

  test('a new one is looked at here first', () async {
    final keeper = keep(FakeShortcuts());
    addTearDown(keeper.dispose);
    final capital = combination(PhysicalKeyboardKey.keyV, {shift});
    expect(await keeper.check(_view, capital), ShortcutProblem.needsModifier);
    expect(shortcuts.calls, isEmpty);
    shortcuts.problems[v.usbKey] = ShortcutProblem.takenBySystem;
    expect(await keeper.check(_view, v), ShortcutProblem.takenBySystem);
    expect(await keeper.check(_start, s), isNull);
  });

  test('where the system keeps the keys a recording takes none away', () async {
    final keeper = keep(FakeShortcuts());
    addTearDown(keeper.dispose);
    shortcuts.problems[v.usbKey] = ShortcutProblem.needsConsent;
    await keeper.update(usual);
    expect(keeper.isUpToTheSystem, isTrue);
    shortcuts.problems.clear();
    shortcuts.shownAs.addAll({'view': 'Ctrl+Alt+X', 'start': 'Ctrl+Alt+Y'});
    await keeper.retry();
    expect(keeper.value[_view], (problem: null, shownAs: 'Ctrl+Alt+X'));
    expect(keeper.isUpToTheSystem, isTrue);
    await keeper.pause();
    await keeper.resume();
    expect(shortcuts.calls.toSet(), {'apply view start'});
  });

  test('the user can be asked again', () async {
    final keeper = keep(FakeShortcuts());
    addTearDown(keeper.dispose);
    await keeper.update(usual);
    await keeper.askAgain();
    expect(shortcuts.calls, ['apply view start', 'apply ', 'apply view start']);
    await keeper.retry();
    expect(shortcuts.calls.last, 'apply view start');
    expect(shortcuts.calls, hasLength(4));
  });

  test('nothing comes after the end', () async {
    final keeper = keep(FakeShortcuts());
    shortcuts.delay = const Duration(milliseconds: 20);
    final work = keeper.update(usual);
    keeper.dispose();
    await work;
    shortcuts.press('view');
    await pumpEventQueue();
    expect(pressed, isEmpty);
    expect(failures, isEmpty);
  });
}

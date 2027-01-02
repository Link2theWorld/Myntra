import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/src/bridge/api/common.dart' as common;
import 'package:myntra_native/src/bridge/api/window.dart' as wire;
import 'package:myntra_native/src/real/window.dart';
import 'package:myntra_native/testing.dart';

import 'contract/window.dart';
import 'support.dart';

void main() {
  final system = _Wire()..install();

  group('fake', () => windowContract(_FakeRig.new));
  group('real', () => windowContract(() => _RealRig(system)));
  group('the runner', _runnersContract);

  test('a state older than the last one is dropped', () async {
    final window = _RealRig(system).window;
    await window.open(title: 'Myntra', look: look);
    system
      ..tell(revision: 9, visible: true)
      ..tell(revision: 8, visible: false);
    await settle();
    expect(window.snapshot.visible, isTrue);
  });

  test('calls go over one after the other, whatever became of them', () async {
    final window = _RealRig(system).window;
    await window.open(title: 'Myntra', look: look);
    system.calls.clear();
    system.failNext('window.toggle');
    final first = window.toggle();
    final others = [window.toggle(), window.show(), window.hide()];
    await expectLater(first, failsWith('window.toggle'));
    await Future.wait(others);
    expect(system.calls, [
      'toggle',
      'toggle done',
      'toggle',
      'toggle done',
      'show',
      'hide',
    ]);
  });

  test('leaving is told, and whether it is for an update', () async {
    _RealRig(system).window
      ..setLeaving(true)
      ..setLeaving(true, forUpdate: true)
      ..setLeaving(false);
    expect(system.leaving, ['true', 'true for an update', 'false']);
  });

  test('without a tray the fake minimizes instead of hiding', () async {
    final native = FakeNative(tray: FakeTray(place: TrayPlace.absent));
    await native.window.show();
    await native.window.hide();
    expect(native.window.snapshot.visible, isTrue);
    expect(native.window.snapshot.minimized, isTrue);
  });

  test('on the way out the fake hides even without a tray', () async {
    final native = FakeNative(tray: FakeTray(place: TrayPlace.absent));
    await native.window.show();
    native.window.setLeaving(true);
    await native.window.hide();
    expect(native.window.snapshot.visible, isFalse);
  });

  test(
    'the fake tray and hotkeys move the fake window by themselves',
    () async {
      final native = FakeNative();
      native.tray.click();
      expect(native.window.snapshot.visible, isTrue);
      await native.shortcuts.apply(const [
        Shortcut(
          'window',
          usbKey: 0x00070010,
          modifiers: {ShortcutModifier.control},
          description: '',
          runs: Runs.toggleWindow,
        ),
      ]);
      native.shortcuts.press('window');
      expect(native.window.snapshot.visible, isFalse);
    },
  );
}

/// A runner that is made anew from the template loses all of this without a word.
void _runnersContract() {
  String read(String path) => File('stage/$path').readAsStringSync();

  /// In this order.
  void expectIn(String path, List<String> parts) {
    final source = read(path);
    int from = 0;
    for (final part in parts) {
      final at = source.indexOf(part, from);
      expect(at, isNonNegative, reason: '$path has lost "$part"');
      from = at;
    }
  }

  test('of a Mac', () {
    expectIn('macos/Runner/Base.lproj/MainMenu.xib', [
      'visibleAtLaunch="NO"',
      'customClass="MainFlutterWindow"',
    ]);
    expectIn('macos/Runner/MainFlutterWindow.swift', [
      'attach_window',
      'engine.run(withEntrypoint: nil)',
    ]);
    expectIn('macos/Runner/AppDelegate.swift', [
      'native.early()',
      'app_will_launch()',
      'applicationShouldTerminateAfterLastWindowClosed',
      'return false',
      'applicationShouldHandleReopen',
      'reopen()',
      'return false',
      '.terminateLater',
      'applicationSupportsSecureRestorableState',
      'return true',
    ]);
  });

  test('of Windows', () {
    expectIn('windows/runner/main.cpp', [
      'LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32',
      'native->early()',
      'AttachConsole(ATTACH_PARENT_PROCESS)',
      'CoInitializeEx',
      'native->claim()',
      'window.Create',
    ]);
    expect(read('windows/runner/main.cpp'), isNot(contains('FreeLibrary')));
    expectIn('windows/runner/flutter_window.cpp', [
      'attach_window',
      'WM_FONTCHANGE',
      'ReloadSystemFonts',
    ]);
    expect(
      read('windows/runner/flutter_window.cpp'),
      isNot(contains('Show()')),
      reason: 'the library shows the window',
    );
    expectIn('windows/runner/win32_window.cpp', [
      'case WM_DPICHANGED',
      'SetWindowPos',
      'case WM_ACTIVATE',
      'SetFocus(child_content_)',
    ]);
    expectIn('windows/runner/runner.exe.manifest', [
      'PerMonitorV2',
      '{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}',
    ]);
  });

  test('of Linux', () {
    expectIn('linux/runner/main.cc', [
      'init_x11_threads();',
      'native->early()',
      'my_application_new',
    ]);
    expectIn('linux/runner/my_application.cc', [
      'kIconSize = 256',
      'set_icon(window)',
      'gtk_window_set_titlebar',
      'gtk_widget_realize',
      'attach_window',
      'g_set_prgname(APPLICATION_ID)',
      'G_APPLICATION_HANDLES_COMMAND_LINE',
    ]);
    expect(
      read('linux/runner/my_application.cc'),
      isNot(contains('first-frame')),
      reason: 'the library shows the window',
    );
  });
}

final class _FakeRig implements WindowRig {
  @override
  final FakeWindow window = FakeWindow();

  @override
  void darken({required bool dark}) => window.change(screenDark: dark);

  @override
  void askToClose() => window.askToClose();

  @override
  List<bool> askToQuit(QuitReason reason) {
    final answers = <bool>[];
    unawaited(window.askToQuit(reason).then(answers.add));
    return answers;
  }
}

final class _RealRig implements WindowRig {
  _RealRig(this._system) {
    _system.reset();
  }

  final _Wire _system;

  @override
  final AppWindow window = RealWindow();

  @override
  void darken({required bool dark}) => _system.tell(screenDark: dark);

  @override
  void askToClose() => _system.events.add(
    const wire.WindowEvent(kind: wire.WindowEventKind.closeAsked),
  );

  @override
  List<bool> askToQuit(QuitReason reason) => _system.askToQuit(reason);
}

final class _Wire extends PlayedWire {
  late StreamController<wire.WindowEvent> events;
  late Map<int, List<bool>> _answers;
  late wire.WindowState _state;
  final calls = <String>[];
  final leaving = <String>[];
  String? _failure;

  void failNext(String code) => _failure = code;

  void reset() {
    events = StreamController();
    _answers = {};
    calls.clear();
    leaving.clear();
    _state = const wire.WindowState(
      revision: 0,
      visible: false,
      focused: false,
      minimized: false,
      maximized: false,
      fullScreen: false,
      pinned: false,
      screenDark: false,
      bounds: wire.Area(left: 0, top: 0, width: 0, height: 0),
      scale: 1,
    );
  }

  void tell({
    int? revision,
    bool? visible,
    bool? screenDark,
    wire.Area? bounds,
  }) {
    _state = wire.WindowState(
      revision: revision ?? _state.revision + 1,
      visible: visible ?? _state.visible,
      focused: _state.focused,
      minimized: _state.minimized,
      maximized: _state.maximized,
      fullScreen: _state.fullScreen,
      pinned: _state.pinned,
      screenDark: screenDark ?? _state.screenDark,
      bounds: bounds ?? _state.bounds,
      scale: _state.scale,
    );
    events.add(
      wire.WindowEvent(kind: wire.WindowEventKind.state, state: _state),
    );
  }

  List<bool> askToQuit(QuitReason reason) {
    final ticket = _answers.length + 1;
    events.add(
      wire.WindowEvent(
        kind: wire.WindowEventKind.quitAsked,
        quit: wire.QuitReason.values.byName(reason.name),
        ticket: ticket,
      ),
    );
    return _answers[ticket] = [];
  }

  @override
  Stream<wire.WindowEvent> crateApiWindowWindowEvents() => events.stream;

  @override
  Future<wire.WindowOpening> crateApiWindowWindowOpen({
    required wire.WindowSetup setup,
  }) async {
    final placement = setup.placement;
    tell(
      bounds: placement == null
          ? null
          : wire.Area(
              left: placement.left ?? 0,
              top: placement.top ?? 0,
              width: placement.width,
              height: placement.height,
            ),
    );
    return wire.WindowOpening(state: _state, canPosition: true, canPin: true);
  }

  @override
  Future<void> crateApiWindowWindowToggle() async {
    calls.add('toggle');
    await pumpEventQueue(times: 3);
    calls.add('toggle done');
    if (_failure case final code?) {
      _failure = null;
      throw common.Failure(
        kind: common.FailureKind.denied,
        code: code,
        detail: '',
      );
    }
  }

  @override
  Future<void> crateApiWindowWindowShow() async {
    calls.add('show');
    tell(visible: true);
  }

  @override
  Future<void> crateApiWindowWindowHide() async {
    calls.add('hide');
    final bounds = _state.bounds;
    events.add(
      wire.WindowEvent(
        kind: wire.WindowEventKind.placement,
        placement: wire.Placement(
          left: bounds.left,
          top: bounds.top,
          width: bounds.width,
          height: bounds.height,
          maximized: false,
        ),
      ),
    );
    tell(visible: false);
  }

  @override
  void crateApiWindowWindowAnswerQuit({
    required int ticket,
    required bool leave,
  }) => _answers[ticket]!.add(leave);

  @override
  void crateApiWindowWindowSetLeaving({
    required bool isLeaving,
    required bool forUpdate,
  }) => leaving.add(forUpdate ? '$isLeaving for an update' : '$isLeaving');
}

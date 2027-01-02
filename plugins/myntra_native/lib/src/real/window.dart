import 'dart:async';
import 'dart:ui';

import '../api/window.dart';
import '../bridge/api/window.dart' as wire;
import '../streams.dart';
import 'wire.dart';

/// Stands for a departure that nobody asked for.
const _ownAccord = 0;

final class RealWindow implements AppWindow {
  final _snapshots = Latest(const WindowSnapshot());
  final _placements = StreamController<SavedPlacement>.broadcast();
  final _closeRequests = StreamController<void>.broadcast();
  final _quitRequests = Waiting<QuitRequest>();
  late final _events = Tap(wire.windowEvents, _onEvent);
  Future<void> _last = Future.value();
  int _revision = -1;
  bool _canPosition = true;
  bool _canPin = false;

  @override
  Future<WindowSnapshot> open({
    required String title,
    required WindowLook look,
    SavedPlacement? placement,
  }) => _open(
    wire.WindowSetup(
      title: title,
      placement: placement?.sealed,
      look: look.sealed,
      failurePage: false,
    ),
  );

  @override
  Future<void> openFailurePage({required String title}) {
    final isDark =
        PlatformDispatcher.instance.platformBrightness == Brightness.dark;
    final look = (
      background: Color(isDark ? 0xFF000000 : 0xFFFFFFFF),
      dark: isDark,
    );
    return _open(
      wire.WindowSetup(title: title, look: look.sealed, failurePage: true),
    );
  }

  Future<WindowSnapshot> _open(wire.WindowSetup setup) async {
    _events.open();
    final opening = await _inTurn(() => wire.windowOpen(setup: setup));
    _canPosition = opening.canPosition;
    _canPin = opening.canPin;
    _onState(opening.state, always: true);
    return snapshot;
  }

  /// Three presses of a key are three turns, and one that failed does not keep the
  /// next one waiting.
  Future<T> _inTurn<T>(Future<T> Function() call) {
    final answer = _last.then((_) => ask(call));
    _last = answer.then((_) {}, onError: (_) {});
    return answer;
  }

  void _onEvent(wire.WindowEvent event) {
    switch (event) {
      case wire.WindowEvent(kind: wire.WindowEventKind.state, :final state?):
        _onState(state);
      case wire.WindowEvent(
        kind: wire.WindowEventKind.placement,
        :final placement?,
      ):
        _placements.add(placement.opened);
      case wire.WindowEvent(kind: wire.WindowEventKind.closeAsked):
        _closeRequests.add(null);
      case wire.WindowEvent(
        kind: wire.WindowEventKind.quitAsked,
        :final quit?,
        :final ticket?,
      ):
        _quitRequests.add(_request(quit, ticket));
      default:
    }
  }

  /// The answer to `open` can come after a newer state.
  void _onState(wire.WindowState state, {bool always = false}) {
    if (state.revision > _revision) {
      _revision = state.revision;
      _snapshots.add(state.opened(canPosition: _canPosition, canPin: _canPin));
    } else if (always) {
      _snapshots.add(
        snapshot.onComputer(canPosition: _canPosition, canPin: _canPin),
      );
    }
  }

  QuitRequest _request(wire.QuitReason reason, int ticket) {
    bool isAnswered = false;
    return QuitRequest(QuitReason.values.byName(reason.name), ({
      required leave,
    }) {
      if (!isAnswered) {
        isAnswered = true;
        wire.windowAnswerQuit(ticket: ticket, leave: leave);
      }
    });
  }

  @override
  WindowSnapshot get snapshot => _snapshots.value!;

  @override
  Stream<WindowSnapshot> get snapshots => _snapshots.stream;

  @override
  Stream<SavedPlacement> get placements => _placements.stream;

  @override
  Stream<void> get closeRequests => _closeRequests.stream;

  @override
  Stream<QuitRequest> get quitRequests => _quitRequests.stream;

  @override
  Future<void> show() => _inTurn(wire.windowShow);

  @override
  Future<void> hide() => _inTurn(wire.windowHide);

  @override
  Future<void> toggle() => _inTurn(wire.windowToggle);

  @override
  Future<void> minimize() => _inTurn(wire.windowMinimize);

  @override
  Future<void> toggleMaximized() => _inTurn(wire.windowToggleMaximized);

  @override
  Future<void> leaveFullScreen() => _inTurn(wire.windowLeaveFullScreen);

  @override
  Future<bool> setPinned(bool pinned) =>
      _inTurn(() => wire.windowSetPinned(pinned: pinned));

  @override
  void setLeaving(bool leaving) =>
      wire.windowAnswerQuit(ticket: _ownAccord, leave: leaving);

  @override
  void setLook(WindowLook look) => wire.windowSetLook(look: look.sealed);

  @override
  void setTitleBar(TitleBarShape shape) => wire.windowSetTitleBar(
    bar: wire.TitleBar(
      height: shape.height,
      holes: [for (final hole in shape.holes) hole.sealed],
      maximizeButton: shape.maximizeButton?.sealed,
    ),
  );

  @override
  Future<SavedPlacement?> placementNow() async =>
      (await _inTurn(wire.windowPlacementNow))?.opened;

  @override
  Future<List<DisplayInfo>> displays() async => [
    for (final display in await ask(wire.windowDisplays))
      (
        area: display.area.opened,
        workArea: display.workArea.opened,
        scale: display.scale,
        primary: display.primary,
      ),
  ];
}

extension on wire.Area {
  Rect get opened => Rect.fromLTWH(left, top, width, height);
}

extension on Rect {
  wire.Area get sealed =>
      wire.Area(left: left, top: top, width: width, height: height);
}

extension on WindowLook {
  wire.WindowLook get sealed =>
      wire.WindowLook(background: background.toARGB32(), dark: dark);
}

extension on SavedPlacement {
  wire.Placement get sealed => wire.Placement(
    left: topLeft?.dx,
    top: topLeft?.dy,
    width: size.width,
    height: size.height,
    scale: scale,
    maximized: maximized,
  );
}

extension on wire.Placement {
  SavedPlacement get opened => SavedPlacement(
    size: Size(width, height),
    topLeft: switch ((left, top)) {
      (final left?, final top?) => Offset(left, top),
      _ => null,
    },
    scale: scale,
    maximized: maximized,
  );
}

extension on wire.WindowState {
  WindowSnapshot opened({required bool canPosition, required bool canPin}) =>
      WindowSnapshot(
        visible: visible,
        focused: focused,
        minimized: minimized,
        maximized: maximized,
        fullScreen: fullScreen,
        pinned: pinned,
        screenDark: screenDark,
        bounds: bounds.opened,
        scale: scale,
        canPosition: canPosition,
        canPin: canPin,
      );
}

extension on WindowSnapshot {
  WindowSnapshot onComputer({
    required bool canPosition,
    required bool canPin,
  }) => WindowSnapshot(
    visible: visible,
    focused: focused,
    minimized: minimized,
    maximized: maximized,
    fullScreen: fullScreen,
    pinned: pinned,
    screenDark: screenDark,
    bounds: bounds,
    scale: scale,
    canPosition: canPosition,
    canPin: canPin,
  );
}

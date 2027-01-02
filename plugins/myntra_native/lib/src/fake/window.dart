import 'dart:async';
import 'dart:ui';

import '../api/window.dart';
import '../streams.dart';
import 'part.dart';

final class FakeWindow extends FakePart implements AppWindow {
  FakeWindow({bool canPosition = true, bool canPin = true})
    : _snapshots = Latest(
        WindowSnapshot(canPosition: canPosition, canPin: canPin),
      );

  final Latest<WindowSnapshot> _snapshots;
  final _placements = StreamController<SavedPlacement>.broadcast();
  final _closeRequests = StreamController<void>.broadcast();
  final _quitRequests = Waiting<QuitRequest>();

  List<DisplayInfo> screens = const [
    (
      area: Rect.fromLTWH(0, 0, 1440, 900),
      workArea: Rect.fromLTWH(0, 25, 1440, 875),
      scale: 2,
      primary: true,
    ),
  ];

  /// As on a desktop without a tray.
  bool hidesByMinimizing = false;

  bool _isLeaving = false;

  void Function(bool isLeaving)? onLeaving;

  bool get isLeaving => _isLeaving;

  WindowLook? look;
  TitleBarShape? titleBar;
  bool isFailurePage = false;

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
  Future<WindowSnapshot> open({
    required String title,
    required WindowLook look,
    SavedPlacement? placement,
  }) => act('open $title', () {
    this.look = look;
    final size = placement?.size ?? const Size(1000, 700);
    change(
      bounds: (placement?.topLeft ?? const Offset(100, 100)) & size,
      maximized: placement?.maximized ?? false,
    );
    return snapshot;
  });

  @override
  Future<void> openFailurePage({required String title}) =>
      act('openFailurePage $title', () => isFailurePage = true);

  @override
  Future<void> show() => act('show', appear);

  /// As when the system side shows it by itself.
  void appear() => change(visible: true, minimized: false, focused: true);

  @override
  Future<void> hide() => act('hide', _disappear);

  void _disappear() {
    _placements.add(_placement);
    hidesByMinimizing && !isLeaving
        ? change(visible: true, minimized: true, focused: false)
        : change(visible: false, focused: false);
  }

  @override
  Future<void> toggle() => act('toggle', flip);

  /// As when the system side shows or hides it by itself.
  void flip() => snapshot.isSeen && snapshot.focused ? _disappear() : appear();

  @override
  Future<void> minimize() =>
      act('minimize', () => change(minimized: true, focused: false));

  @override
  Future<void> toggleMaximized() =>
      act('toggleMaximized', () => change(maximized: !snapshot.maximized));

  @override
  Future<void> leaveFullScreen() =>
      act('leaveFullScreen', () => change(fullScreen: false));

  @override
  Future<bool> setPinned(bool pinned) => act('setPinned $pinned', () {
    change(pinned: pinned && snapshot.canPin);
    return snapshot.pinned;
  });

  @override
  void setLeaving(bool leaving, {bool forUpdate = false}) {
    calls.add(
      leaving && forUpdate ? 'setLeaving for an update' : 'setLeaving $leaving',
    );
    _leave(leaving);
  }

  void _leave(bool leaving) {
    _isLeaving = leaving;
    onLeaving?.call(leaving);
  }

  @override
  void setLook(WindowLook look) {
    calls.add('setLook');
    this.look = look;
  }

  @override
  void setTitleBar(TitleBarShape shape) {
    calls.add('setTitleBar');
    titleBar = shape;
  }

  @override
  Future<SavedPlacement?> placementNow() =>
      act('placementNow', () => _placement);

  @override
  Future<List<DisplayInfo>> displays() => act('displays', () => screens);

  SavedPlacement get _placement => SavedPlacement(
    size: snapshot.bounds.size,
    topLeft: snapshot.canPosition ? snapshot.bounds.topLeft : null,
    maximized: snapshot.maximized,
  );

  /// As when the user or the system changes it.
  void change({
    bool? visible,
    bool? focused,
    bool? minimized,
    bool? maximized,
    bool? fullScreen,
    bool? pinned,
    bool? screenDark,
    Rect? bounds,
  }) {
    final now = snapshot;
    _snapshots.add(
      WindowSnapshot(
        visible: visible ?? now.visible,
        focused: focused ?? now.focused,
        minimized: minimized ?? now.minimized,
        maximized: maximized ?? now.maximized,
        fullScreen: fullScreen ?? now.fullScreen,
        pinned: pinned ?? now.pinned,
        screenDark: screenDark ?? now.screenDark,
        bounds: bounds ?? now.bounds,
        scale: now.scale,
        canPosition: now.canPosition,
        canPin: now.canPin,
      ),
    );
    if (bounds != null) {
      _placements.add(_placement);
    }
  }

  void askToClose() => _closeRequests.add(null);

  /// Completes with the first answer. Only the user may still turn it down.
  Future<bool> askToQuit(QuitReason reason) {
    final answer = Completer<bool>();
    if (reason != QuitReason.user) {
      _leave(true);
    }
    _placements.add(_placement);
    _quitRequests.add(
      QuitRequest(reason, ({required leave}) {
        if (!answer.isCompleted) {
          _leave(leave);
          answer.complete(leave);
        }
      }),
    );
    return answer.future;
  }
}

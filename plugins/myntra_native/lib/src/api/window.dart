import 'dart:ui';

typedef WindowLook = ({Color background, bool dark});

/// Wayland has no [topLeft], and only Windows has the [scale] it was saved at.
final class SavedPlacement {
  final Size size;
  final Offset? topLeft;
  final double? scale;
  final bool maximized;

  const SavedPlacement({
    required this.size,
    this.topLeft,
    this.scale,
    this.maximized = false,
  });

  @override
  bool operator ==(Object other) =>
      other is SavedPlacement &&
      size == other.size &&
      topLeft == other.topLeft &&
      scale == other.scale &&
      maximized == other.maximized;

  @override
  int get hashCode => Object.hash(size, topLeft, scale, maximized);

  @override
  String toString() =>
      'SavedPlacement($topLeft, $size, scale $scale, maximized $maximized)';
}

/// [screenDark] covers a locked screen, one that is off, and another user's session.
/// [canPosition] and [canPin] are about this computer.
final class WindowSnapshot {
  final bool visible;
  final bool focused;
  final bool minimized;
  final bool maximized;
  final bool fullScreen;
  final bool pinned;
  final bool screenDark;
  final Rect bounds;
  final double scale;
  final bool canPosition;
  final bool canPin;

  const WindowSnapshot({
    this.visible = false,
    this.focused = false,
    this.minimized = false,
    this.maximized = false,
    this.fullScreen = false,
    this.pinned = false,
    this.screenDark = false,
    this.bounds = Rect.zero,
    this.scale = 1,
    this.canPosition = true,
    this.canPin = false,
  });

  bool get isSeen => visible && !minimized && !screenDark;
}

enum QuitReason { user, session, installer, signal }

/// Only the first [answer] counts.
final class QuitRequest {
  final QuitReason reason;
  final void Function({required bool leave}) answer;

  const QuitRequest(this.reason, this.answer);
}

/// The system side drags, maximizes, opens the system menu and offers the window
/// layouts by itself, everywhere in the top [height] but in the [holes].
final class TitleBarShape {
  final double height;
  final List<Rect> holes;
  final Rect? maximizeButton;

  const TitleBarShape({
    required this.height,
    this.holes = const [],
    this.maximizeButton,
  });
}

typedef DisplayInfo = ({Rect area, Rect workArea, double scale, bool primary});

abstract interface class AppWindow {
  /// Leaves the window hidden until [show].
  Future<WindowSnapshot> open({
    required String title,
    required WindowLook look,
    SavedPlacement? placement,
  });

  Future<void> openFailurePage({required String title});

  WindowSnapshot get snapshot;

  /// Every listener gets the current one first.
  Stream<WindowSnapshot> get snapshots;

  /// Once it has come to rest, before it hides, and before a [QuitRequest].
  Stream<SavedPlacement> get placements;

  Stream<void> get closeRequests;

  /// Waits for a listener, and a new one takes over from the one before.
  Stream<QuitRequest> get quitRequests;

  Future<void> show();

  /// Minimizes instead where nothing would bring a hidden window back.
  Future<void> hide();

  Future<void> toggle();

  Future<void> minimize();

  Future<void> toggleMaximized();

  Future<void> leaveFullScreen();

  /// Completes with how it is now, whatever was asked for.
  Future<bool> setPinned(bool pinned);

  /// Once it is settled that Myntra leaves, and not only asked about: from now on
  /// [hide] hides even without a tray, and the system proxy is not taken over any more.
  /// Should Myntra break off on the way, its watcher puts the proxy back, or [forUpdate]
  /// leaves it to the next version. The first one counts until somebody calls it off.
  void setLeaving(bool leaving, {bool forUpdate = false});

  void setLook(WindowLook look);

  void setTitleBar(TitleBarShape shape);

  Future<SavedPlacement?> placementNow();

  Future<List<DisplayInfo>> displays();
}

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:myntra_native/myntra_native.dart';

/// Tells the system which part of the window moves it: the top [height] of [child]
/// without what a [TitleBarHole] or the [TitleBarMaximizeButton] covers. It belongs
/// above everything that can lie over the title bar, dialogs and menus too.
class TitleBarScope extends StatefulWidget {
  final AppWindow window;
  final double height;
  final Widget child;

  const TitleBarScope({
    super.key,
    required this.window,
    required this.height,
    required this.child,
  });

  @override
  State<TitleBarScope> createState() => _TitleBarScopeState();
}

/// Takes presses itself instead of moving the window by them: a button in the title
/// bar, or a menu that reaches over it.
class TitleBarHole extends _TitleBarMark {
  const TitleBarHole({super.key, required super.child})
    : super(isMaximizeButton: false);
}

/// Windows offers its layouts here and maximizes by itself, so a press only arrives on
/// the other systems.
class TitleBarMaximizeButton extends _TitleBarMark {
  const TitleBarMaximizeButton({super.key, required super.child})
    : super(isMaximizeButton: true);
}

class _TitleBarScopeState extends State<TitleBarScope> {
  final _marks = <_RenderMark>{};
  TitleBarShape? _told;

  @override
  void initState() {
    super.initState();
    _lookAfterFrame();
  }

  /// What moves, scrolls or comes up changes the shape without a build of its own. This
  /// asks for no frame, so an interface that stands still costs nothing.
  void _lookAfterFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _tell();
        _lookAfterFrame();
      }
    }, debugLabel: 'TitleBarScope');
  }

  void _tell() {
    final holes = <Rect>[];
    Rect? maximizeButton;
    for (final mark in _marks) {
      final area = mark.area;
      if (area == null || area.top >= widget.height || area.isEmpty) {
        continue;
      }
      if (mark.isMaximizeButton) {
        maximizeButton = area;
      } else {
        holes.add(area);
      }
    }
    final told = _told;
    if (told == null ||
        told.height != widget.height ||
        told.maximizeButton != maximizeButton ||
        !listEquals(told.holes, holes)) {
      final shape = TitleBarShape(
        height: widget.height,
        holes: holes,
        maximizeButton: maximizeButton,
      );
      _told = shape;
      widget.window.setTitleBar(shape);
    }
  }

  @override
  Widget build(BuildContext context) =>
      _TitleBarMarks(marks: _marks, child: widget.child);
}

class _TitleBarMarks extends InheritedWidget {
  final Set<_RenderMark> marks;

  const _TitleBarMarks({required this.marks, required super.child});

  @override
  bool updateShouldNotify(_TitleBarMarks old) => marks != old.marks;
}

abstract class _TitleBarMark extends SingleChildRenderObjectWidget {
  final bool isMaximizeButton;

  const _TitleBarMark({
    super.key,
    required this.isMaximizeButton,
    required Widget super.child,
  });

  /// A page that another one covers stays laid out, and only its animations stop.
  static bool _isOnTop(BuildContext context) =>
      TickerMode.valuesOf(context).enabled;

  static Set<_RenderMark>? _marksOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TitleBarMarks>()?.marks;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMark(
    isMaximizeButton: isMaximizeButton,
    isOnTop: _isOnTop(context),
    marks: _marksOf(context),
  );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) {
    (renderObject as _RenderMark)
      ..isOnTop = _isOnTop(context)
      ..marks = _marksOf(context);
  }
}

final class _RenderMark extends RenderProxyBox {
  final bool isMaximizeButton;
  bool isOnTop;
  Set<_RenderMark>? _marks;

  _RenderMark({
    required this.isMaximizeButton,
    required this.isOnTop,
    required Set<_RenderMark>? marks,
  }) : _marks = marks;

  set marks(Set<_RenderMark>? marks) {
    _marks?.remove(this);
    _marks = marks?..add(this);
  }

  /// Where it can be seen.
  Rect? get area => isOnTop && attached && hasSize && _isPainted
      ? MatrixUtils.transformRect(getTransformTo(null), Offset.zero & size)
      : null;

  bool get _isPainted {
    RenderObject node = this;
    while (true) {
      final parent = node.parent;
      if (parent == null) {
        return true;
      }
      if (!parent.paintsChild(node)) {
        return false;
      }
      node = parent;
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _marks?.add(this);
  }

  @override
  void detach() {
    _marks?.remove(this);
    super.detach();
  }
}

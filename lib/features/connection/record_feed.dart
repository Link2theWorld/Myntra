import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

/// A segment's list under the minute each record started in: its empty
/// state, the scrollbar with a time hint, and following the newest.
class RecordFeedView<T> extends StatefulWidget {
  final MinuteRows<T> rows;
  final bool isEmpty;
  final bool isSearching;
  final NullStatus nullStatus;
  final ScrollController controller;
  final DateTime? Function(double fraction) timeAt;
  final bool following;
  final VoidCallback onStopFollowing;
  final VoidCallback onFollow;

  /// Whether the pointer rests on a list with records in it, told on desktop.
  final ValueChanged<bool> onHover;
  final Widget Function(T item) itemBuilder;
  final bool addAutomaticKeepAlives;

  const RecordFeedView({
    super.key,
    required this.rows,
    required this.isEmpty,
    required this.isSearching,
    required this.nullStatus,
    required this.controller,
    required this.timeAt,
    required this.following,
    required this.onStopFollowing,
    required this.onFollow,
    required this.onHover,
    required this.itemBuilder,
    this.addAutomaticKeepAlives = true,
  });

  @override
  State<RecordFeedView<T>> createState() => _RecordFeedViewState<T>();
}

class _RecordFeedViewState<T> extends State<RecordFeedView<T>> {
  late final _physics = FollowEndScrollPhysics(
    isFollowing: () => widget.following,
  );
  var _pointerIn = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final controller = widget.controller;
      if (mounted &&
          !widget.following &&
          controller.hasClients &&
          FollowEndScrollPhysics.isAtEnd(controller.position)) {
        widget.onFollow();
      }
    });
  }

  @override
  void didUpdateWidget(RecordFeedView<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_pointerIn && widget.isEmpty != oldWidget.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _tellHover();
        }
      });
    }
  }

  void _setPointerIn(bool pointerIn) {
    _pointerIn = pointerIn;
    _tellHover();
  }

  void _tellHover() => widget.onHover(_pointerIn && !widget.isEmpty);

  @override
  Widget build(BuildContext context) {
    final list = NullStatusSwitcher(
      isEmpty: widget.isEmpty,
      isSearching: widget.isSearching,
      nullStatus: widget.nullStatus,
      child: FloatingScrollbar(
        controller: widget.controller,
        hintBuilder: (fraction) => widget.timeAt(fraction)?.showFull ?? '',
        child: ScrollToEndBox(
          controller: widget.controller,
          enable: widget.following,
          onCancelToEnd: widget.onStopFollowing,
          onResumeToEnd: widget.onFollow,
          child: RecordMinuteList<T>(
            rows: widget.rows,
            physics: _physics,
            controller: widget.controller,
            padding: context.listInsets.page(bottom: 16 + context.bottomInset),
            itemBuilder: widget.itemBuilder,
            addAutomaticKeepAlives: widget.addAutomaticKeepAlives,
          ),
        ),
      ),
    );
    if (!isDesktopPlatform) {
      return list;
    }
    return MouseRegion(
      onEnter: (_) => _setPointerIn(true),
      onExit: (_) => _setPointerIn(false),
      child: list,
    );
  }
}

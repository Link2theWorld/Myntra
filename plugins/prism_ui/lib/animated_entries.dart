import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:prism_ui/item_position.dart';

/// Each entry runs on a controller of its own, so a change made while another
/// entry still moves leaves that one running.
class EntryTransitions<K> {
  final TickerProvider vsync;

  /// Runs once [K] has collapsed, outside the frame that finished it, so the
  /// owner may drop the entry with setState even while being built.
  final ValueChanged<K> onLeft;

  final _controllers = <K, AnimationController>{};
  final _leaving = <K>{};
  final _positions = <K, ItemPosition>{};

  EntryTransitions({required this.vsync, required this.onLeft});

  Animation<double>? animationOf(K key) => _controllers[key];

  bool isLeaving(K key) => _leaving.contains(key);

  Iterable<K> get leaving => _leaving;

  /// Places the staying [keys] in one run of rounded rows, ahead of
  /// [trailing] rows that close it; a leaving key keeps the place it had.
  void place(Iterable<K> keys, {int trailing = 0}) {
    final staying = keys.where((key) => !isLeaving(key)).toList();
    final count = staying.length + trailing;
    for (final (index, key) in staying.indexed) {
      _positions[key] = ItemPosition.get(index, count);
    }
  }

  ItemPosition positionOf(K key) => _positions[key] ?? ItemPosition.middle;

  void leave(K key, Duration duration) {
    if (!_leaving.add(key)) {
      return;
    }
    (_controllers[key] ??= _create(key))
      ..duration = duration
      ..reverse();
  }

  AnimationController _create(K key) {
    final controller = AnimationController(vsync: vsync, value: 1);
    controller.addStatusListener((status) {
      if (!status.isDismissed || !_leaving.remove(key)) {
        return;
      }
      _controllers.remove(key);
      scheduleMicrotask(() {
        controller.dispose();
        _positions.remove(key);
        onLeft(key);
      });
    });
    return controller;
  }

  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    _controllers.clear();
  }
}

class EntryTransition extends StatelessWidget {
  static final _fade = CurveTween(curve: const Interval(0.5, 1));
  static final _size = CurveTween(curve: Curves.easeInOutCubic);

  final Animation<double>? animation;
  final bool leaving;
  final Widget child;

  const EntryTransition({
    super.key,
    required this.animation,
    this.leaving = false,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final animation = this.animation ?? kAlwaysCompleteAnimation;
    return IgnorePointer(
      ignoring: leaving,
      child: SizeTransition(
        sizeFactor: animation.drive(_size),
        alignment: Alignment.topCenter,
        child: FadeTransition(opacity: animation.drive(_fade), child: child),
      ),
    );
  }
}

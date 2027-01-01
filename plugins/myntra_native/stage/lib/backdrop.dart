import 'package:flutter/widgets.dart';

/// Moves all the time, so that a window nobody sees but that is still drawn is found.
class Backdrop extends StatefulWidget {
  const Backdrop({super.key});

  /// For what is to be measured without a picture to draw in between.
  static final isStill = ValueNotifier(false);

  static void Function(PointerDownEvent press)? onPress;

  @override
  State<Backdrop> createState() => _BackdropState();
}

class _BackdropState extends State<Backdrop>
    with SingleTickerProviderStateMixin {
  late final _turns = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );

  @override
  void initState() {
    super.initState();
    Backdrop.isStill.addListener(_follow);
    _follow();
  }

  @override
  void dispose() {
    Backdrop.isStill.removeListener(_follow);
    _turns.dispose();
    super.dispose();
  }

  void _follow() => Backdrop.isStill.value ? _turns.stop() : _turns.repeat();

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (press) => Backdrop.onPress?.call(press),
    child: ColoredBox(
      color: const Color(0xFFF2F5F8),
      child: Center(
        child: RotationTransition(
          turns: _turns,
          child: const SizedBox.square(
            dimension: 120,
            child: ColoredBox(color: Color(0xFF3568D4)),
          ),
        ),
      ),
    ),
  );
}

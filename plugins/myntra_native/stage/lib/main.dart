import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:myntra_native/myntra_native.dart';

void say(Map<String, Object?> line) => stdout.writeln(jsonEncode(line));

Future<void> main() async {
  MyntraBinding.ensureInitialized();
  if (Platform.environment['SPIN'] != null) {
    runApp(const _Spin());
    int frames = 0;
    SchedulerBinding.instance.addPersistentFrameCallback((_) => frames++);
    Timer.periodic(const Duration(seconds: 1), (_) => say({'event': 'tick', 'frames': frames}));
  } else {
    runApp(const _Bar());
  }
  say({'event': 'ready'});
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line == 'quit') break;
  }
  exit(0);
}

class _Bar extends StatelessWidget {
  const _Bar();

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) => say({
      'event': 'down',
      'x': event.position.dx.round(),
      'y': event.position.dy.round(),
      'buttons': event.buttons,
    }),
    onPointerUp: (event) => say({'event': 'up', 'x': event.position.dx.round(), 'y': event.position.dy.round()}),
    onPointerCancel: (event) => say({'event': 'cancel'}),
    child: const Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: Color(0xFFE0E0E0),
        child: Stack(
          children: [
            Positioned(left: 0, right: 0, top: 0, height: 40, child: ColoredBox(color: Color(0xFF3568D4))),
            Positioned(left: 100, width: 100, top: 0, height: 40, child: ColoredBox(color: Color(0xFF20B060))),
            Positioned(right: 46, width: 46, top: 0, height: 40, child: ColoredBox(color: Color(0xFFD08020))),
          ],
        ),
      ),
    ),
  );
}

class _Spin extends StatefulWidget {
  const _Spin();

  @override
  State<_Spin> createState() => _SpinState();
}

class _SpinState extends State<_Spin> with SingleTickerProviderStateMixin {
  late final _turns = AnimationController(vsync: this, duration: const Duration(seconds: 4))..repeat();

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xFFF2F5F8),
    child: Center(child: RotationTransition(turns: _turns, child: const SizedBox.square(dimension: 120, child: ColoredBox(color: Color(0xFF3568D4))))),
  );
}

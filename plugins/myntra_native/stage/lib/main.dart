import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:myntra_native/myntra_native.dart';

void say(Map<String, Object?> line) => stdout.writeln(jsonEncode(line));

Future<void> main() async {
  MyntraBinding.ensureInitialized();
  runApp(const _Bar());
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

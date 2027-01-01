import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

import 'stage.dart';

/// `--fake` plays everything on a desktop that is not there.
Future<void> main(List<String> arguments) async {
  MyntraBinding.ensureInitialized();
  runApp(const _Backdrop());
  final native = arguments.contains('--fake')
      ? FakeNative()
      : await startMyntraNative(edition: 'stage');
  final stage = Stage(native, stdout.writeln);
  stdout.writeln(jsonEncode({'event': 'ready', 'app': native.identity.appId}));
  final orders = stdin.transform(utf8.decoder).transform(const LineSplitter());
  await for (final line in orders) {
    if (line == 'quit') {
      break;
    }
    await stage.take(line);
  }
  await stdout.flush();
  exit(0);
}

/// Moves all the time, so that a window nobody sees but that is still drawn is found.
class _Backdrop extends StatefulWidget {
  const _Backdrop();

  @override
  State<_Backdrop> createState() => _BackdropState();
}

class _BackdropState extends State<_Backdrop>
    with SingleTickerProviderStateMixin {
  late final _turns = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  )..repeat();

  @override
  void dispose() {
    _turns.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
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
  );
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show runApp;
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

import 'backdrop.dart';
import 'scenes/window.dart';
import 'stage.dart';

/// `--fake` plays everything but the window on a desktop that is not there, and
/// `--closed` leaves the window to an order.
Future<void> main(List<String> arguments) async {
  MyntraBinding.ensureInitialized();
  runApp(const Backdrop());
  final real = await startMyntraNative(edition: 'stage');
  final native = arguments.contains('--fake') ? FakeNative() : real;
  if (!arguments.contains('--closed')) {
    await showStageWindow(real.window);
  }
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

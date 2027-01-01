import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show runApp;
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

import 'backdrop.dart';
import 'stage.dart';

/// `--fake` plays everything on a desktop that is not there.
Future<void> main(List<String> arguments) async {
  MyntraBinding.ensureInitialized();
  runApp(const Backdrop());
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

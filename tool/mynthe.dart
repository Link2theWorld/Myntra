import 'dart:io';

import 'package.dart' show hostArch, hostOs;
import 'src/package/mynthe.dart';
import 'src/package/steps.dart';

Future<void> main(List<String> arguments) async {
  try {
    final os = hostOs();
    if (arguments.isNotEmpty || os == null) {
      throw const PackageError('usage: dart tool/mynthe.dart');
    }
    final target = MyntheTarget.of(os, hostArch());
    stdout.writeln(await fetchMynthe(Directory.current.path, target));
  } on PackageError catch (error) {
    stderr.writeln('mynthe: $error');
    exit(1);
  }
}

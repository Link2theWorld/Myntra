import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/desktop/launch/data_folder_lock.dart';
import 'package:flutter_test/flutter_test.dart';

/// The `dart` next to the program that runs this test.
String get _dart {
  var folder = File(Platform.resolvedExecutable).parent;
  while (folder.uri.pathSegments.reversed.skip(1).first != 'cache') {
    folder = folder.parent;
  }
  final name = Platform.isWindows ? 'dart.exe' : 'dart';
  return '${folder.path}/dart-sdk/bin/$name';
}

/// Holds the lock from another program, as another Myntra does, until it is told to go.
const _other = r'''
import 'dart:io';

Future<void> main(List<String> arguments) async {
  final file = await File(arguments.single).open(mode: FileMode.append);
  try {
    await file.lock();
    print('held');
  } on FileSystemException {
    print('taken');
  }
  await stdin.drain<void>();
}
''';

void main() {
  late Directory folder;
  late File script;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('data folder 数据 ');
    script = File('${folder.path}/other.dart')..writeAsStringSync(_other);
  });

  tearDown(() => folder.deleteSync(recursive: true));

  Future<(Process, String)> another() async {
    final process = await Process.start(_dart, [
      script.path,
      '${folder.path}${Platform.pathSeparator}${DataFolderLock.fileName}',
    ]);
    final said = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first;
    return (process, await said);
  }

  test('makes the folder and leaves the file empty', () async {
    final data = '${folder.path}${Platform.pathSeparator}below';
    final lock = await DataFolderLock.take(data, patience: Duration.zero);
    await lock!.release();
    final file = File(
      '$data${Platform.pathSeparator}${DataFolderLock.fileName}',
    );
    expect(file.lengthSync(), 0);
  });

  test('another program is kept out until this one lets go', () async {
    final lock = await DataFolderLock.take(
      folder.path,
      patience: Duration.zero,
    );
    final (kept, answer) = await another();
    expect(answer, 'taken');
    await kept.stdin.close();
    await kept.exitCode;

    await lock!.release();
    final (let, second) = await another();
    expect(second, 'held');
    await let.stdin.close();
    await let.exitCode;
  });

  test('waits for one that is on its way out, and not for ever', () async {
    final (process, answer) = await another();
    expect(answer, 'held');
    expect(
      await DataFolderLock.take(
        folder.path,
        patience: const Duration(milliseconds: 250),
      ),
      isNull,
    );
    final waiting = DataFolderLock.take(folder.path);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await process.stdin.close();
    final lock = await waiting;
    expect(lock, isNotNull);
    await lock!.release();
  });
}

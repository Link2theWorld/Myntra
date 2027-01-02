import 'dart:io';

import 'package:fl_clash/desktop/helper/helper_site.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory folder;
  late HelperFiles files;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('helper_files');
    files = HelperFiles();
  });

  tearDown(() => folder.deleteSync(recursive: true));

  String file(String name, List<int> bytes) {
    final file = File('${folder.path}/$name')..writeAsBytesSync(bytes);
    return file.path;
  }

  test('the hash of the core is kept, and a failure is not', () async {
    final core = '${folder.path}/core';
    await expectLater(
      files.coreHash(core),
      throwsA(isA<FileSystemException>()),
    );
    file('core', 'abc'.codeUnits);
    const abc =
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
    expect(await files.coreHash(core), abc);
    File(core).deleteSync();
    expect(await files.coreHash(core), abc);
  });

  test('two files are the same down to the last byte', () async {
    final bytes = List.generate(200000, (at) => at % 251);
    final one = file('one', bytes);
    expect(await files.isSame(one, file('same', bytes)), isTrue);
    for (final at in [0, 65535, 65536, 199999]) {
      final other = file('other $at', [...bytes]..[at] ^= 1);
      expect(await files.isSame(one, other), isFalse, reason: 'byte $at');
    }
    expect(await files.isSame(one, file('short', bytes.sublist(1))), isFalse);
    expect(await files.isSame(file('a', []), file('b', [])), isTrue);
  });

  test('a file that changes is compared again', () async {
    final one = file('one', [1, 2, 3]);
    final other = file('other', [1, 2, 3]);
    expect(await files.isSame(one, other), isTrue);
    File(other)
      ..writeAsBytesSync([1, 2, 4])
      ..setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
    expect(await files.isSame(one, other), isFalse);
  });

  test('a missing file is an error, and no answer', () async {
    final one = file('one', [1]);
    await expectLater(
      files.isSame(one, '${folder.path}/none'),
      throwsA(isA<FileSystemException>()),
    );
  });
}

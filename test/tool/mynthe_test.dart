import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/src/package/mynthe.dart';
import '../../tool/src/package/steps.dart';

List<int> _release(MyntheTarget target, {String? without}) {
  final archive = Archive();
  final folder = 'mynthe-9.8.7-${target.platform}';
  for (final name in [...target.code, ...target.notices, 'README.md']) {
    if (name == without) continue;
    archive.add(ArchiveFile.bytes('$folder/$name', utf8.encode('$name\n')));
  }
  return target.extension == 'zip'
      ? ZipEncoder().encodeBytes(archive)
      : gzip.encode(TarEncoder().encodeBytes(archive));
}

Matcher _fails(String words) => throwsA(
  isA<PackageError>().having((error) => '$error', 'message', contains(words)),
);

void main() {
  late Directory root;
  late List<Uri> asked;

  setUp(() {
    root = Directory.systemTemp.createTempSync('mynthe_fetch_');
    Directory(p.join(root.path, 'tool')).createSync();
    asked = [];
  });
  tearDown(() => root.deleteSync(recursive: true));

  void pin(MyntheTarget target, List<int> release) =>
      File(p.join(root.path, mynthePinPath)).writeAsStringSync(
        jsonEncode({
          'tag': 'v9.8.7',
          'commit': 'a' * 40,
          for (final platform in ['macos_arm64', 'windows_x64', 'linux_x64'])
            '${platform}_sha256':
                platform == target.platform.replaceAll('-', '_')
                ? '${sha256.convert(release)}'
                : '0' * 64,
        }),
      );

  Future<String> fetch(MyntheTarget target, List<int> release) => fetchMynthe(
    root.path,
    target,
    download: (url, to) async {
      asked.add(url);
      await to.writeAsBytes(release);
    },
  );

  test('the pin names one release and the archive of every platform', () {
    final pin = readMynthePin(Directory.current.path);
    expect(pin.sha256.values.toSet(), hasLength(MyntheTarget.values.length));
    expect(
      '${pin.url(MyntheTarget.windowsX64)}',
      '$myntheReleases/${pin.tag}/'
          'mynthe-${pin.tag.substring(1)}-windows-x64.zip',
    );
  });

  test('a host without a release of its own is turned away', () {
    expect(
      MyntheTarget.of(ReleaseOs.macos, ReleaseArch.arm64),
      MyntheTarget.macosArm64,
    );
    for (final (os, arch) in [
      (ReleaseOs.macos, ReleaseArch.amd64),
      (ReleaseOs.windows, ReleaseArch.arm64),
      (ReleaseOs.linux, ReleaseArch.arm64),
    ]) {
      expect(() => MyntheTarget.of(os, arch), _fails('has no'));
    }
  });

  for (final target in MyntheTarget.values) {
    test('unpacks what the packages ship of ${target.platform}', () async {
      final release = _release(target);
      pin(target, release);
      final folder = await fetch(target, release);
      expect(folder, target.directory(root.path));
      expect(
        Directory(folder).listSync().map((entry) => p.basename(entry.path)),
        unorderedEquals([...target.code, ...target.notices]),
      );
      final core = File(target.executable(root.path));
      expect(core.readAsStringSync(), '${target.code.first}\n');
      if (!Platform.isWindows) {
        expect(core.statSync().modeString(), 'rwxr-xr-x');
      }
    });
  }

  test('asks for a release once, and puts back what changed since', () async {
    const target = MyntheTarget.linuxX64;
    final release = _release(target);
    pin(target, release);
    await fetch(target, release);
    final core = File(target.executable(root.path))..writeAsStringSync('other');
    final stray = File(p.join(target.directory(root.path), 'stray.so'))
      ..writeAsStringSync('stray');
    await fetch(target, release);
    expect(asked, hasLength(1));
    expect(core.readAsStringSync(), 'mynthe\n');
    expect(stray.existsSync(), isFalse);
  });

  test('takes nothing but the pinned bytes', () async {
    const target = MyntheTarget.windowsX64;
    final release = _release(target);
    pin(target, release);
    await expectLater(
      fetch(target, [...release, 0]),
      _fails('expected ${sha256.convert(release)}'),
    );
    expect(Directory(target.directory(root.path)).existsSync(), isFalse);
    expect(await fetch(target, release), isNotEmpty);

    final kept = File(
      p.join(root.path, 'build', 'mynthe', 'mynthe-9.8.7-windows-x64.zip'),
    );
    expect(kept.existsSync(), isTrue);
    kept.writeAsStringSync('broken on disk');
    await fetch(target, release);
    expect(asked, hasLength(3));
  });

  test('a release that lacks a file is refused whole', () async {
    const target = MyntheTarget.windowsX64;
    final release = _release(target, without: 'wintun.dll');
    pin(target, release);
    await expectLater(fetch(target, release), _fails('wintun.dll'));
    expect(Directory(target.directory(root.path)).existsSync(), isFalse);
  });

  test('a pin that is not whole is refused', () {
    void write(Object pin) => File(
      p.join(root.path, mynthePinPath),
    ).writeAsStringSync(jsonEncode(pin));
    expect(() => readMynthePin(root.path), _fails('missing'));
    write(const ['v1']);
    expect(() => readMynthePin(root.path), _fails('JSON object'));
    write({'tag': 'latest'});
    expect(() => readMynthePin(root.path), _fails('invalid tag'));
    write({'tag': 'v1.0.0', 'commit': 'a' * 40, 'macos_arm64_sha256': 'x'});
    expect(() => readMynthePin(root.path), _fails('macos_arm64_sha256'));
  });
}

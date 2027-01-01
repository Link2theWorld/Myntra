import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:path/path.dart' as p;

import 'steps.dart';

const mynthePinPath = 'tool/mynthe_pin.json';
const myntheReleases =
    'https://github.com/Link2theWorld/mynthe/releases/download';

/// Where the bundles keep the notices; the rpm and the deb move the folder to
/// where their distributions look.
const myntheNoticesFolder = 'licenses/mynthe';

const _notices = ['LICENSE', 'THIRD-PARTY-LICENSES.txt'];

enum MyntheTarget {
  macosArm64('macos-arm64', 'tar.gz', ['mynthe'], _notices),
  windowsX64(
    'windows-x64',
    'zip',
    ['mynthe.exe', 'wintun.dll'],
    [..._notices, 'wintun-LICENSE.txt'],
  ),
  linuxX64('linux-x64', 'tar.gz', ['mynthe'], _notices);

  const MyntheTarget(this.platform, this.extension, this.code, this.notices);

  final String platform;
  final String extension;

  /// The executable, then what it loads from its own folder.
  final List<String> code;
  final List<String> notices;

  String get _pinKey => '${platform.replaceAll('-', '_')}_sha256';

  String directory(String root) => p.join(root, 'build', 'mynthe', platform);

  String executable(String root) => p.join(directory(root), code.first);

  static MyntheTarget of(ReleaseOs os, ReleaseArch arch) {
    return switch ((os, arch)) {
      (ReleaseOs.macos, ReleaseArch.arm64) => macosArm64,
      (ReleaseOs.windows, ReleaseArch.amd64) => windowsX64,
      (ReleaseOs.linux, ReleaseArch.amd64) => linuxX64,
      _ => throw PackageError('Mynthe has no ${os.name} ${arch.name} release'),
    };
  }
}

class MynthePin {
  const MynthePin({
    required this.tag,
    required this.commit,
    required this.sha256,
  });

  final String tag;
  final String commit;
  final Map<MyntheTarget, String> sha256;

  String folder(MyntheTarget target) =>
      'mynthe-${tag.substring(1)}-${target.platform}';

  String archive(MyntheTarget target) =>
      '${folder(target)}.${target.extension}';

  Uri url(MyntheTarget target) =>
      Uri.parse('$myntheReleases/$tag/${archive(target)}');
}

MynthePin readMynthePin(String root) {
  final file = File(p.join(root, mynthePinPath));
  if (!file.existsSync()) throw const PackageError('missing $mynthePinPath');
  final Object? decoded;
  try {
    decoded = jsonDecode(file.readAsStringSync());
  } on FormatException catch (error) {
    throw PackageError('invalid $mynthePinPath: ${error.message}');
  }
  if (decoded is! Map) {
    throw const PackageError('$mynthePinPath must contain a JSON object');
  }
  String read(String key, String pattern) {
    final value = decoded is Map ? decoded[key] : null;
    if (value is! String || !RegExp('^$pattern\$').hasMatch(value)) {
      throw PackageError('invalid $key in $mynthePinPath: $value');
    }
    return value;
  }

  return MynthePin(
    tag: read('tag', r'v\d+\.\d+\.\d+(?:-[0-9A-Za-z.]+)?'),
    commit: read('commit', '[0-9a-f]{40}'),
    sha256: {
      for (final target in MyntheTarget.values)
        target: read(target._pinKey, '[0-9a-f]{64}'),
    },
  );
}

typedef MyntheDownload = Future<void> Function(Uri url, File to);

/// Downloads the pinned release unless build/ already holds it, and unpacks
/// it afresh, so the folder answered never holds anything but the pinned files.
Future<String> fetchMynthe(
  String root,
  MyntheTarget target, {
  MyntheDownload download = _download,
}) async {
  final pin = readMynthePin(root);
  final expected = pin.sha256[target]!;
  final directory = target.directory(root);
  final archive = File(p.join(p.dirname(directory), pin.archive(target)));
  if (!archive.existsSync() || await _sha256Of(archive) != expected) {
    archive.parent.createSync(recursive: true);
    final partial = File('${archive.path}.part');
    try {
      await download(pin.url(target), partial);
      final actual = await _sha256Of(partial);
      if (actual != expected) {
        throw PackageError(
          '${pin.url(target)} has SHA-256 $actual, expected $expected',
        );
      }
      partial.renameSync(archive.path);
    } finally {
      if (partial.existsSync()) partial.deleteSync();
    }
  }
  _unpack(archive, pin.folder(target), target, directory);
  return directory;
}

Future<String> _sha256Of(File file) async =>
    '${await sha256.bind(file.openRead()).first}';

void _unpack(
  File archive,
  String folder,
  MyntheTarget target,
  String directory,
) {
  final bytes = archive.readAsBytesSync();
  final files = target.extension == 'zip'
      ? ZipDecoder().decodeBytes(bytes)
      : TarDecoder().decodeBytes(gzip.decode(bytes));
  final wanted = [...target.code, ...target.notices];
  final found = {
    for (final name in wanted) name: files.findFile('$folder/$name'),
  };
  for (final MapEntry(key: name, value: file) in found.entries) {
    if (file == null || !file.isFile) {
      throw PackageError('${archive.path} has no $folder/$name');
    }
  }
  Directory(directory).createSync(recursive: true);
  for (final entry in Directory(directory).listSync(followLinks: false)) {
    if (!wanted.contains(p.basename(entry.path))) {
      entry.deleteSync(recursive: true);
    }
  }
  for (final MapEntry(key: name, value: file) in found.entries) {
    _replace(
      File(p.join(directory, name)),
      file!.readBytes()!,
      executable: target.code.contains(name),
    );
  }
}

/// A new file each time, as macOS kills a program whose signed pages change
/// under the same inode.
void _replace(File file, List<int> bytes, {required bool executable}) {
  final next = File('${file.path}.new')..writeAsBytesSync(bytes, flush: true);
  if (!Platform.isWindows) {
    final mode = executable ? '755' : '644';
    final chmod = Process.runSync('chmod', [mode, next.path]);
    if (chmod.exitCode != 0) throw PackageError('${chmod.stderr}');
  }
  next.renameSync(file.path);
}

const _attempts = 4;

Future<void> _download(Uri url, File to) async {
  final client = HttpClient()
    ..findProxy = HttpClient.findProxyFromEnvironment
    ..connectionTimeout = const Duration(seconds: 30);
  try {
    for (var attempt = 1; ; attempt++) {
      try {
        final response = await (await client.getUrl(url)).close();
        if (response.statusCode != HttpStatus.ok) {
          await response.drain<void>();
          throw HttpException('answered ${response.statusCode}', uri: url);
        }
        await response.pipe(to.openWrite());
        return;
      } on IOException catch (error) {
        if (attempt == _attempts) {
          throw PackageError('cannot download $url: $error');
        }
        stderr.writeln('download of $url failed, trying again: $error');
        await Future<void>.delayed(Duration(seconds: 5 * attempt));
      }
    }
  } finally {
    client.close(force: true);
  }
}

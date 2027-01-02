// Draws the icons of the tray, and the one of the program on Windows, from
// `assets_source/images/icon`. `dart tool/tray_icons.dart [folder]` writes them
// below that folder, and below this repository without one. It needs `rsvg-convert`.
import 'dart:io';
import 'dart:typed_data';

const _source = 'assets_source/images/icon';
const _target = 'assets/images/tray';

const _states = [1, 2, 3, 4, 5, 6];

/// The menu bar gives these their color, so what only differs in that is left out.
const _templates = {1: 'glyph', 4: 'status_4', 5: 'status_5', 6: 'status_6'};

const _points = 18;
const _scales = {'': 1, '2.0x/': 2, '3.0x/': 3, '4.0x/': 4};

/// 16 and 20 for a small icon at 100% and 125%, up to 64 at 400%.
const _traySizes = [16, 20, 24, 32, 40, 48, 64];
const _programSizes = [..._traySizes, 96, 128, 256];

Future<void> main(List<String> arguments) async {
  final root = arguments.isEmpty ? '.' : arguments.single;

  Future<void> write(String file, Uint8List bytes) async {
    final target = File('$root/$file');
    await target.parent.create(recursive: true);
    await target.writeAsBytes(bytes);
  }

  Future<void> writeScales(String folder, int state, String svg) async {
    for (final MapEntry(key: scale, value: times) in _scales.entries) {
      final picture = await _draw(svg, _points * times);
      await write('$_target/$folder/${scale}status_$state.png', picture);
    }
  }

  Future<void> writeIco(String file, String svg, List<int> sizes) async {
    final pictures = [for (final size in sizes) await _draw(svg, size)];
    await write(file, ico(Map.fromIterables(sizes, pictures)));
  }

  for (final state in _states) {
    final svg = await File('$_source/status_$state.svg').readAsString();
    await writeScales('unix', state, svg);
    await writeIco('$_target/windows/status_$state.ico', svg, _traySizes);
  }
  for (final MapEntry(key: state, value: name) in _templates.entries) {
    final svg = await File('$_source/$name.svg').readAsString();
    await writeScales('macos', state, inBlack(svg));
  }
  final connected = await File('$_source/status_2.svg').readAsString();
  await writeIco(
    'windows/runner/resources/app_icon.ico',
    connected,
    _programSizes,
  );
}

Future<Uint8List> _draw(String svg, int size) async {
  final renderer = await Process.start('rsvg-convert', [
    '--width=$size',
    '--height=$size',
  ]);
  renderer.stdin.write(svg);
  await renderer.stdin.close();
  final errors = renderer.stderr.transform(systemEncoding.decoder).join();
  final picture = BytesBuilder(copy: false);
  await renderer.stdout.forEach(picture.add);
  if (await renderer.exitCode != 0) {
    throw ProcessException('rsvg-convert', const [], await errors);
  }
  return picture.takeBytes();
}

String inBlack(String svg) =>
    svg.replaceAll(RegExp('#[0-9A-Fa-f]{6}'), '#000000');

Uint8List ico(Map<int, Uint8List> pictures) {
  const head = 6;
  const entry = 16;
  final table = ByteData(head + entry * pictures.length)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, pictures.length, Endian.little);
  final file = BytesBuilder();
  int start = table.lengthInBytes;
  for (final (nth, MapEntry(key: size, value: picture))
      in pictures.entries.indexed) {
    final at = head + entry * nth;
    // 256 does not fit, and is written as 0.
    table
      ..setUint8(at, size & 0xff)
      ..setUint8(at + 1, size & 0xff)
      ..setUint16(at + 4, 1, Endian.little)
      ..setUint16(at + 6, 32, Endian.little)
      ..setUint32(at + 8, picture.length, Endian.little)
      ..setUint32(at + 12, start, Endian.little);
    start += picture.length;
  }
  file.add(table.buffer.asUint8List());
  pictures.values.forEach(file.add);
  return file.takeBytes();
}

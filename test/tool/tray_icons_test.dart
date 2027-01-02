import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/tray_icons.dart';

/// Where each picture of an ICO file is, by its size.
Map<int, Uint8List> _picturesOf(Uint8List file) {
  final numbers = ByteData.sublistView(file);
  expect(numbers.getUint16(0, Endian.little), 0);
  expect(numbers.getUint16(2, Endian.little), 1);
  return {
    for (int nth = 0; nth < numbers.getUint16(4, Endian.little); nth++)
      if (6 + 16 * nth case final at)
        numbers.getUint8(at) == 0
            ? 256
            : numbers.getUint8(at): Uint8List.sublistView(
          file,
          numbers.getUint32(at + 12, Endian.little),
          numbers.getUint32(at + 12, Endian.little) +
              numbers.getUint32(at + 8, Endian.little),
        ),
  };
}

int _widthOf(Uint8List png) => ByteData.sublistView(png).getUint32(16);

void main() {
  test('an ICO file holds each picture as it came', () {
    final pictures = {
      16: Uint8List.fromList([1, 2, 3]),
      48: Uint8List.fromList([4]),
      256: Uint8List.fromList([5, 6]),
    };
    expect(_picturesOf(ico(pictures)), pictures);
  });

  test('a template has no color left', () {
    expect(
      inBlack('<path stroke="#3FC2B0"/><path fill="#fff000"/>'),
      '<path stroke="#000000"/><path fill="#000000"/>',
    );
  });

  test('the files of Windows have every size a taskbar asks for', () {
    const tray = [16, 20, 24, 32, 40, 48, 64];
    for (final (file, sizes) in [
      for (int state = 1; state <= 6; state++)
        ('assets/images/tray/windows/status_$state.ico', tray),
      ('windows/runner/resources/app_icon.ico', [...tray, 96, 128, 256]),
    ]) {
      final pictures = _picturesOf(File(file).readAsBytesSync());
      expect(pictures.keys, sizes, reason: file);
      for (final MapEntry(key: size, value: png) in pictures.entries) {
        expect(_widthOf(png), size, reason: file);
      }
    }
  });

  test('the pictures of the others are 18 points at each scale', () {
    for (final folder in ['macos', 'unix']) {
      for (final (scale, width) in const [
        ('.', 18),
        ('2.0x', 36),
        ('3.0x', 54),
        ('4.0x', 72),
      ]) {
        final files = Directory(
          'assets/images/tray/$folder/$scale',
        ).listSync().whereType<File>();
        expect(files, isNotEmpty);
        for (final file in files) {
          expect(_widthOf(file.readAsBytesSync()), width, reason: file.path);
        }
      }
    }
  });
}

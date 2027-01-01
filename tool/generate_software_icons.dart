import 'dart:io';

const sourceDir = 'assets_source/images/software';
const outputDir = 'assets/images/software';
const iconSize = 128;

/// The corner the icons of the other programs in the list have: a continuous
/// one that starts 32% in from each edge.
const tileOutline =
    'M32,0H68C90.4,0 100,9.6 100,32V68C100,90.4 90.4,100 68,100'
    'H32C9.6,100 0,90.4 0,68V32C0,9.6 9.6,0 32,0Z';

Future<void> main() async {
  final sources = [
    await for (final entry in Directory(sourceDir).list())
      if (entry is File && entry.path.endsWith('.webp')) entry,
  ]..sort((a, b) => a.path.compareTo(b.path));
  final temp = await Directory.systemTemp.createTemp('software_icons_');
  try {
    for (final source in sources) {
      final name = source.uri.pathSegments.last;
      await _run('dwebp', [source.path, '-o', '${temp.path}/art.png']);
      final tile = File('${temp.path}/tile.svg');
      await tile.writeAsString(
        '<svg xmlns="http://www.w3.org/2000/svg" '
        'xmlns:xlink="http://www.w3.org/1999/xlink" '
        'width="100" height="100" viewBox="0 0 100 100">'
        '<clipPath id="tile"><path d="$tileOutline"/></clipPath>'
        '<image xlink:href="art.png" width="100" height="100" '
        'clip-path="url(#tile)"/></svg>',
      );
      final raster = '${temp.path}/tile.png';
      await _run('rsvg-convert', [
        '-w',
        '$iconSize',
        '-h',
        '$iconSize',
        '-o',
        raster,
        tile.path,
      ]);
      await _run('cwebp', [
        '-q',
        '85',
        '-m',
        '6',
        '-sharp_yuv',
        raster,
        '-o',
        '$outputDir/$name',
      ]);
      stdout.writeln('Generated $outputDir/$name');
    }
  } finally {
    await temp.delete(recursive: true);
  }
}

Future<void> _run(String executable, List<String> arguments) async {
  final result = await Process.run(executable, arguments);
  if (result.exitCode != 0) {
    throw ProcessException(
      executable,
      arguments,
      '${result.stderr}',
      result.exitCode,
    );
  }
}

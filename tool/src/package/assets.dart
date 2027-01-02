import 'dart:io';

import 'package:fl_clash/common/release_asset.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

const _native = 'myntra_native';

List<String> packagesNotBuildingAssets(String pubspec) {
  final document = loadYaml(pubspec);
  if (document is! Map) return const [];
  final defines = (document['hooks'] as Map?)?['user_defines'];
  if (defines is! Map) return const [];
  return [
    for (final MapEntry(:key, :value) in defines.entries)
      if (value is Map && value['build_assets'] == false) key.toString(),
  ]..sort();
}

/// The packages whose library the app in [root] would miss. It does without that of
/// myntra_native until something in `lib/` starts it.
List<String> packagesMissingAssets(String root) => [
  for (final package in _packagesNotBuildingAssets(root))
    if (package != _native || _startsNative(root)) package,
];

List<String> _packagesNotBuildingAssets(String root) =>
    packagesNotBuildingAssets(
      File(p.join(root, 'pubspec.yaml')).readAsStringSync(),
    );

bool _startsNative(String root) => Directory(p.join(root, 'lib'))
    .listSync(recursive: true)
    .whereType<File>()
    .where((file) => file.path.endsWith('.dart'))
    .any((file) => file.readAsStringSync().contains('startMyntraNative('));

/// What a bundle of the app in [root] lacks once pubspec.yaml has myntra_native built.
List<String> nativeLibraryFailures(String bundle, ReleaseOs os, String root) {
  final library = switch (os) {
    ReleaseOs.windows => '$_native.dll',
    ReleaseOs.macos => 'Contents/Frameworks/$_native.framework/$_native',
    _ => 'lib/lib$_native.so',
  };
  return [
    if (!_packagesNotBuildingAssets(root).contains(_native) &&
        !File(p.join(bundle, library)).existsSync())
      'missing $library',
  ];
}

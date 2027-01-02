import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_rust/native_toolchain_rust.dart';

/// `hooks.user_defines.myntra_native` of the app takes `build_assets: false`, for
/// runs that never load the library.
Future<void> main(List<String> arguments) =>
    build(arguments, (input, output) async {
      if (!input.config.buildCodeAssets ||
          input.userDefines['build_assets'] == false ||
          !const {
            OS.macOS,
            OS.windows,
            OS.linux,
          }.contains(input.config.code.targetOS)) {
        return;
      }
      await RustBuilder(
        assetName: 'src/library.dart',
        cratePath: 'rust',
        // ignore: experimental_member_use
        extraCargoEnvironmentVariables: {
          'CARGO_ENCODED_RUSTFLAGS': _withoutFolders(input.packageRoot),
        },
      ).run(input: input, output: output);
    });

/// Rust writes the path of every source into the library, and with it the name of
/// whoever built it. Of the folders that fit a path, the last one here counts.
String _withoutFolders(Uri package) {
  final all = Platform.environment;
  final home = all[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
  final folders = {
    'home': home,
    'rustup': all['RUSTUP_HOME'] ?? (home == null ? null : '$home/.rustup'),
    'cargo': all['CARGO_HOME'] ?? (home == null ? null : '$home/.cargo'),
    'myntra': File.fromUri(package.resolve('../..')).path,
  };
  return [
    for (final MapEntry(key: name, value: folder) in folders.entries)
      if (folder != null) '--remap-path-prefix=$folder=$name',
  ].join('\x1f');
}

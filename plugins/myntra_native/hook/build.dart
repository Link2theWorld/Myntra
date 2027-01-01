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
      await const RustBuilder(
        assetName: 'src/library.dart',
        cratePath: 'rust',
      ).run(input: input, output: output);
    });

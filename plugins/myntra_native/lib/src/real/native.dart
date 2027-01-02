import '../api/channel.dart';
import '../api/common.dart';
import '../api/helper.dart';
import '../api/icons.dart';
import '../api/launch.dart';
import '../api/native.dart';
import '../api/network.dart';
import '../api/proxy.dart';
import '../api/shortcuts.dart';
import '../api/tray.dart';
import '../api/window.dart';
import '../bridge/api/common.dart' as wire;
import '../bridge/frb_generated.dart';
import 'channel.dart';
import 'helper.dart';
import 'icons.dart';
import 'launch.dart';
import 'network.dart';
import 'proxy.dart';
import 'shortcuts.dart';
import 'tray.dart';
import 'window.dart';
import 'wire.dart';

Future<MyntraNative> startReal({
  required String edition,
  required bool safeMode,
}) async {
  if (!NativeBridge.instance.initialized) {
    await NativeBridge.init();
  }
  final identity = await ask(
    () async => wire.start(edition: edition, safeMode: safeMode),
  );
  return _RealNative((
    displayName: identity.displayName,
    appId: identity.appId,
    schemes: identity.schemes,
    dataDir: identity.dataDir,
    cacheDir: identity.cacheDir,
  ), await RealLaunch.afterStart());
}

final class _RealNative implements MyntraNative {
  _RealNative(this.identity, this.launch);

  @override
  final Identity identity;

  @override
  late final Stream<NativeLogLine> log = wire.logs().map(
    (line) => (level: line.level, block: line.block, text: line.text),
  );

  @override
  final AppWindow window = RealWindow();

  @override
  final LaunchControl launch;

  @override
  final TrayControl tray = RealTray();

  @override
  final GlobalShortcuts shortcuts = RealShortcuts();

  @override
  final AppIcons icons = RealIcons();

  @override
  final ProxyControl systemProxy = RealProxy();

  @override
  final NetworkWatch network = RealNetwork();

  @override
  final CoreChannels channels = RealChannels();

  @override
  final HelperLine helper = RealHelper();
}

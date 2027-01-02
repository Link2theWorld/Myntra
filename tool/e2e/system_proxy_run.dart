import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/proxy.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/concord_service.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/manager/core_manager.dart';
import 'package:fl_clash/manager/proxy_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _port = 17891;
const _takenPort = 17892;

const _plainSetup = SetupState(
  profileId: null,
  profileLastUpdateDate: null,
  profileType: ProfileType.url,
  rules: [],
  proxyGroups: [],
  overrides: ProfileOverrides(),
);

class _Profiles extends Profiles {
  @override
  List<Profile> build() => [
    for (final (index, name) in ['A', 'text', 'nodes', 'B'].indexed)
      Profile.normal(label: name).copyWith(id: index + 1),
  ];
}

/// Runs the app's own actions on a computer that gave it no TUN, where the
/// system proxy is all that keeps a browser off the real address.
final class SystemProxyRun {
  SystemProxyRun({
    required this.check,
    required this.say,
    required this.killCore,
    required this.get,
  });

  final void Function(String what, bool passed, [Object? detail]) check;
  final void Function(String line) say;
  final Future<void> Function() killCore;

  /// Asks the target as another program, through a local port or directly.
  final Future<String?> Function(int? port) get;

  final _service = ConcordService(appPath.corePath);
  late final _container = ProviderContainer(
    overrides: [
      coreHandlerProvider.overrideWithValue(
        // ignore: invalid_use_of_visible_for_testing_member
        CoreController.scoped(_service),
      ),
      systemProxyQueueProvider.overrideWithValue(
        SystemProxyQueue(const NativeSystemProxy()),
      ),
      profilesProvider.overrideWith(_Profiles.new),
      currentProfileIdProvider.overrideWithBuild((_, _) => 1),
      networkSettingProvider.overrideWithBuild(
        (_, _) => const NetworkProps(systemProxy: true),
      ),
      patchClashConfigProvider.overrideWithBuild(
        (_, _) => const PatchClashConfig(mixedPort: _port, mode: Mode.global),
      ),
      setupStateProvider.overrideWith(
        (_, id) => _plainSetup.copyWith(profileId: id),
      ),
    ],
  );
  Timer? _frames;
  var _losses = 0;
  var _watching = false;
  var _proxyFailed = false;
  var _asked = 0;
  final _leaks = <String>{};

  SetupAction get _setup => _container.read(setupActionProvider.notifier);

  bool get _up =>
      _container.read(isStartProvider) &&
      _container.read(coreStatusProvider) == CoreStatus.connected &&
      _service.running;

  /// Runs on two nodes as a profile writes them.
  Future<void> run({
    required Map<String, Object> a,
    required Map<String, Object> b,
  }) async {
    try {
      await _open(a, b);
      final before = await _browse();
      check('a browser starts out direct', _isDirect(before), before);

      await _setup.setRunning(true);
      await _expectVia('A', 'the system proxy carries a browser');
      final watcher = _watch();
      for (var cycle = 0; cycle < 3; cycle++) {
        final losses = _losses;
        await killCore();
        await _until(() => _losses > losses);
        await _expectVia('A', 'a killed Core comes back ($cycle)');
      }
      await _keptDown();
      for (final id in [2, 3]) {
        await _refused(id);
      }
      await _portTaken();
      await _behindScript();
      _container.read(currentProfileIdProvider.notifier).value = 4;
      await _expectVia('B', 'a profile that works is switched to');

      _watching = false;
      await watcher;
      check(
        'a browser never went out directly',
        _leaks.isEmpty,
        '$_asked asked, leaks: $_leaks',
      );
      check(
        'setting the system proxy is never taken for a failure',
        !_proxyFailed,
      );
      await _setup.setRunning(false);
      await _until(() async => await _systemPort() == null);
      final after = await _browse();
      check('a disconnect opens it again', _isDirect(after), after);
      await _letGo();
    } finally {
      _watching = false;
      await _container.read(systemProxyQueueProvider)?.close();
      runApp(const SizedBox());
      await Future<void>.delayed(const Duration(milliseconds: 200));
      _frames?.cancel();
      await _service.close();
    }
  }

  Future<void> _open(Map<String, Object> a, Map<String, Object> b) async {
    loadAppLocalizations(const Locale('en'));
    for (final (id, text) in [
      (1, 'proxies: [${jsonEncode(a)}]'),
      (2, 'proxies: [{name: A, type: http'),
      (3, 'proxies: [${jsonEncode({...a, 'type': 'nothing'})}]'),
      (4, 'proxies: [${jsonEncode(b)}]'),
    ]) {
      final file = File(await appPath.getProfilePath('$id'));
      await file.parent.create(recursive: true);
      await file.writeAsString("$text\nrules: ['MATCH,DIRECT']\n");
    }
    globalState.container = _container;
    _container.listen(coreStatusProvider, (_, status) {
      if (status == CoreStatus.disconnected) _losses++;
    });
    _container.listen(systemProxyFailedProvider, (_, failed) {
      if (failed) _proxyFailed = true;
    });
    // The window may be hidden, and a hidden one draws no frames of its own.
    _frames = Timer.periodic(
      const Duration(milliseconds: 30),
      (_) => WidgetsBinding.instance.scheduleWarmUpFrame(),
    );
    runApp(
      UncontrolledProviderScope(
        container: _container,
        child: const ProxyManager(child: CoreManager(child: SizedBox())),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await _container.read(coreActionProvider.notifier).startCore();
    await _setup.initStatus();
    _container.read(initProvider.notifier).value = true;
  }

  /// Another program takes the port while the Core is gone, so no try brings
  /// the run back until it lets go.
  Future<ServerSocket?> _loseCore() async {
    await killCore();
    ServerSocket? other;
    for (var i = 0; other == null && i < 200; i++) {
      try {
        other = await ServerSocket.bind(InternetAddress.loopbackIPv4, _port);
      } on SocketException {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }
    other?.listen((socket) => socket.destroy());
    if (other == null) say('the Core was back before its port could be taken');
    return other;
  }

  Future<void> _keptDown() async {
    final other = await _loseCore();
    if (other != null) {
      await Future<void>.delayed(const Duration(seconds: 3));
      final phase = _container.read(runRecoveryProvider).phase;
      check(
        'a run that cannot come back is held',
        !_up &&
            phase != RecoveryPhase.none &&
            _container.read(lostRunWebHeldProvider) &&
            await _systemPort() == _port,
        phase,
      );
      await other.close();
      _container.read(commonActionProvider.notifier).reconnect();
    }
    await _expectVia('A', 'it comes back once it can');
  }

  /// The script names the port alone, and the port alone stays once the Core,
  /// and the script with it, may be gone.
  Future<void> _behindScript() async {
    final network = _container.read(networkSettingProvider.notifier);
    network.update(
      (state) => state.copyWith(
        pacMode: true,
        // One of the user's own, as Linux sets no script for the default.
        pacScript: '// own\n$defaultPacScript',
      ),
    );
    await _until(() async => await _systemScript() != null);
    await _expectVia('A', 'a script leads a browser through');
    final losses = _losses;
    await killCore();
    await _until(() => _losses > losses);
    await _expectVia('A', 'a killed Core comes back behind a script');
    network.update((state) => state.copyWith(pacMode: false));
    await _until(() async => await _systemScript() == null);
    await _expectVia('A', 'the port alone leads it through again');
  }

  Future<void> _letGo() async {
    await _setup.setRunning(true);
    await _expectVia('B', 'it connects once more');
    final other = await _loseCore();
    await _until(
      () => _container.read(runRecoveryProvider).phase != RecoveryPhase.none,
    );
    _container.read(commonActionProvider.notifier).abandonRun();
    await _until(() async => await _systemPort() == null);
    final answer = await _browse();
    check('a disconnect opens a held run', _isDirect(answer), answer);
    await other?.close();
  }

  Future<void> _refused(int id) async {
    _container.read(currentProfileIdProvider.notifier).value = id;
    await _until(
      () => _container.read(profileRefusalsProvider).containsKey(id),
    );
    check(
      'profile $id is refused and the one before it goes on',
      _container.read(currentProfileIdProvider) == 1 && _up,
      _container.read(profileRefusalsProvider)[id],
    );
    await _expectVia('A', 'the run is untouched by profile $id');
  }

  Future<void> _portTaken() async {
    final other = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      _takenPort,
    );
    other.listen((socket) => socket.destroy());
    int port() => _container.read(patchClashConfigProvider).mixedPort;
    _container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mixedPort: _takenPort));
    await _until(() => port() == _port);
    check('a port that is taken is given up', port() == _port, port());
    await _expectVia('A', 'the run is back on its port');
    await other.close();
  }

  Future<void> _watch() async {
    _watching = true;
    while (_watching) {
      final answer = await _browse();
      _asked++;
      if (_isDirect(answer)) _leaks.add('$answer');
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  Future<String?> _browse() async => get(await _systemPort());

  Future<void> _expectVia(String node, String what) async {
    String? answer;
    await _until(
      () async => _up && (answer = await _browse()) == 'via-$node',
      tries: 150,
    );
    check(what, answer == 'via-$node', answer);
  }

  static bool _isDirect(String? answer) =>
      answer != null && !answer.startsWith('via-');

  static Future<bool> _until(
    FutureOr<bool> Function() done, {
    int tries = 100,
  }) async {
    for (var i = 0; i < tries; i++) {
      if (await done()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return false;
  }

  static Future<int?> _systemPort() async {
    final (:script, :port) = await _systemSettings();
    if (script == null) return port;
    if (await _scriptPort(script) case final led?) return led;
    // A script that is gone counts only while the settings still name it.
    return (await _systemSettings()).script == script ? port : _systemPort();
  }

  static Future<String?> _systemScript() async =>
      (await _systemSettings()).script;

  /// Read at once, or a change in between would look like no proxy at all.
  static Future<({String? script, int? port})> _systemSettings() async {
    if (Platform.isMacOS) {
      final text = await _ask('scutil', ['--proxy']);
      return (
        script: text.contains('ProxyAutoConfigEnable : 1')
            ? _find(text, r'ProxyAutoConfigURLString : (\S+)')
            : null,
        port: text.contains('HTTPEnable : 1')
            ? int.tryParse('${_find(text, r'HTTPPort : (\d+)')}')
            : null,
      );
    }
    if (Platform.isWindows) {
      final text = await _ask('reg.exe', [
        'query',
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
      ]);
      const server = r'ProxyServer\s+REG_SZ\s+\S*?127\.0\.0\.1:(\d+)';
      return (
        script: _find(text, r'AutoConfigURL\s+REG_SZ\s+(\S+)'),
        port: text.contains(RegExp(r'ProxyEnable\s+REG_DWORD\s+0x1'))
            ? int.tryParse('${_find(text, server)}')
            : null,
      );
    }
    const schema = 'org.gnome.system.proxy';
    final text = await _ask('gsettings', ['list-recursively', schema]);
    final mode = _find(text, "$schema mode '(.+)'");
    return (
      script: mode == 'auto'
          ? _find(text, "$schema autoconfig-url '(.+)'")
          : null,
      port: mode == 'manual'
          ? int.tryParse('${_find(text, '$schema.http port (\\d+)')}')
          : null,
    );
  }

  /// Null where the script, or none at its address, leads out directly.
  static Future<int?> _scriptPort(String url) async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final response = await (await client.getUrl(Uri.parse(url))).close();
      final script = await response.transform(utf8.decoder).join();
      if (script.contains(RegExp(r'PROXY[^"]*DIRECT'))) return null;
      return int.tryParse('${_find(script, r'PROXY 127\.0\.0\.1:(\d+)')}');
    } on IOException {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<String> _ask(String program, List<String> arguments) async =>
      '${(await Process.run(program, arguments)).stdout}';

  static String? _find(String text, String pattern) =>
      RegExp(pattern).firstMatch(text)?.group(1);
}

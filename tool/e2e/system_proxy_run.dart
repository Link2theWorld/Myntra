import 'dart:async';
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
  addedRules: [],
  script: null,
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

  Future<void> run({required int a, required int b}) async {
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
    } finally {
      _watching = false;
      await _container.read(systemProxyQueueProvider)?.close();
      runApp(const SizedBox());
      await Future<void>.delayed(const Duration(milliseconds: 200));
      _frames?.cancel();
      await _service.close();
    }
  }

  Future<void> _open(int a, int b) async {
    loadAppLocalizations(const Locale('en'));
    for (final (id, text) in [
      (1, 'proxies: [{name: A, type: http, server: 127.0.0.1, port: $a}]'),
      (2, 'proxies: [{name: A, type: http'),
      (3, 'proxies: [{name: A, type: nothing, server: 127.0.0.1, port: $a}]'),
      (4, 'proxies: [{name: B, type: http, server: 127.0.0.1, port: $b}]'),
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
  Future<void> _keptDown() async {
    await killCore();
    ServerSocket? other;
    for (var i = 0; other == null && i < 200; i++) {
      try {
        other = await ServerSocket.bind(InternetAddress.loopbackIPv4, _port);
      } on SocketException {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }
    if (other == null) {
      say('the Core was back before its port could be taken');
    } else {
      other.listen((socket) => socket.destroy());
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

  /// The port a browser reads from the system's own settings.
  static Future<int?> _systemPort() async {
    Future<String> ask(String program, List<String> arguments) async =>
        '${(await Process.run(program, arguments)).stdout}';
    int? find(String text, String pattern) =>
        int.tryParse(RegExp(pattern).firstMatch(text)?.group(1) ?? '');

    if (Platform.isMacOS) {
      final text = await ask('scutil', ['--proxy']);
      if (!text.contains(RegExp(r'HTTPEnable : 1'))) return null;
      return find(text, r'HTTPPort : (\d+)');
    }
    if (Platform.isWindows) {
      final text = await ask('reg.exe', [
        'query',
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
      ]);
      if (!text.contains(RegExp(r'ProxyEnable\s+REG_DWORD\s+0x1'))) return null;
      return find(text, r'ProxyServer\s+REG_SZ\s+\S*?127\.0\.0\.1:(\d+)');
    }
    const schema = 'org.gnome.system.proxy';
    final mode = await ask('gsettings', ['get', schema, 'mode']);
    if (!mode.contains('manual')) return null;
    return find(
      await ask('gsettings', ['get', '$schema.http', 'port']),
      r'(\d+)',
    );
  }
}

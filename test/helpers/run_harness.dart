import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/proxy.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/concord_service.dart';
import 'package:fl_clash/core/desktop/concord_session_rpc.dart';
import 'package:fl_clash/core/desktop/launcher.dart';
import 'package:fl_clash/core/desktop/lifecycle.dart';
import 'package:fl_clash/core/desktop/model.dart';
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
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod/misc.dart';

import '../core/desktop/fake_concord_helper.dart';
import '../core/desktop/fakes.dart';
import 'app_paths.dart';
import 'preferences.dart';
import 'test_app.dart';
import 'test_profiles.dart';

const _failsToLaunch = ProcessException('concord', [], 'gone', 2);

/// What the system was asked for, and where its programs now send traffic.
final class FakeSystemProxy implements SystemProxy {
  final calls = <String>[];
  int? port;
  int? _set;
  bool refuses = false;

  @override
  Future<bool> start(
    int port,
    List<String> bypassDomain,
    String? pacScript,
  ) async {
    calls.add('start $port');
    _set = port;
    if (refuses) return false;
    this.port = port;
    return true;
  }

  @override
  Future<SystemProxyHold> hold() async =>
      port == _set ? SystemProxyHold.kept : SystemProxyHold.lost;

  @override
  Future<bool> stop() async {
    calls.add('stop');
    port = null;
    return true;
  }
}

/// Hands out Cores that connect as they launch, as the real ones do.
final class _Launcher implements CoreProcessLauncher {
  _Launcher(this.transport);

  final FakeDesktopCoreTransport transport;
  int launches = 0;
  bool broken = false;

  @override
  Future<CoreProcessLease> start({
    required String sessionId,
    required String address,
  }) async {
    final generation = ++launches;
    if (broken) throw _failsToLaunch;
    transport.connect(pid: generation, generation: generation);
    return _Lease(transport, sessionId, generation);
  }
}

final class _Lease implements CoreProcessLease {
  const _Lease(this.transport, this.sessionId, this.pid);

  final FakeDesktopCoreTransport transport;

  @override
  final String sessionId;

  @override
  final int pid;

  @override
  CoreProcessOwner get owner => CoreProcessOwner.helper;

  @override
  Future<CoreProcessStopResult> stop(Duration timeout) async {
    if (transport.connection?.generation == pid) transport.disconnect(pid);
    return const CoreProcessStopResult(stopped: true, exitConfirmed: true);
  }
}

class _SetupAction extends SetupAction {
  _SetupAction({required this.authorizes});

  final bool authorizes;

  @override
  Future<bool> coreStillAuthorized() async => true;

  @override
  Future<AuthorizeCode> authorizeCore() async =>
      authorizes ? AuthorizeCode.none : AuthorizeCode.error;

  @override
  Duration get sessionEndGrace => const Duration(milliseconds: 500);

  @override
  Duration get minApplyDebounce => Duration.zero;

  @override
  Duration get maxApplyDebounce => Duration.zero;
}

class _SystemAction extends SystemAction {
  @override
  Future<void> closeWindow() async {}

  @override
  Future<void> exitApplication() async {}
}

const _nullSetup = SetupState(
  profileId: null,
  profileLastUpdateDate: null,
  profileType: ProfileType.url,
  rules: [],
  proxyGroups: [],
  overrides: ProfileOverrides(),
);

/// The app from its widgets down to a Core made up on the other side of the
/// wire. [guarded] puts the Helper's block under it; without, or where the user
/// [declines] to install that Helper, the system proxy is all there is.
final class RunHarness {
  RunHarness._(
    this.home,
    this.proxy,
    this.helper,
    this.overrides, {
    required this.declines,
    required this.subscriptions,
  });

  static Future<RunHarness> open({
    bool guarded = false,
    bool declines = false,
    int subscriptions = 4,
    Map<String, Object> saved = const {},
    List<Override> overrides = const [],
  }) async {
    loadAppLocalizations(const Locale('en'));
    final home = await Directory.systemTemp.createTemp('run-harness-');
    addTearDown(() => home.delete(recursive: true));
    await useAppPaths(home);
    await mockPreferences(saved);
    final harness = RunHarness._(
      home,
      FakeSystemProxy(),
      guarded ? FakeConcordHelper() : null,
      overrides,
      declines: declines,
      subscriptions: subscriptions,
    );
    await harness.launch();
    return harness;
  }

  final Directory home;
  final FakeSystemProxy proxy;
  final FakeConcordHelper? helper;
  final List<Override> overrides;
  final bool declines;
  final int subscriptions;

  /// Profiles whose text cannot be read, and ones the Core will not run.
  final unreadable = <int>{};
  final refused = <int>{};

  /// Ones it stops over, and whether it does over any.
  final stopsOver = <int>{};
  bool stopsOverAll = false;
  final takenPorts = <int>{};

  /// What the Core was made to run, in turn.
  final applied = <String>[];

  late FakeDesktopCoreTransport _transport;
  late _Launcher _launcher;
  late ConcordService service;
  late ProviderContainer container;
  bool _closed = true;

  SetupAction get setup => container.read(setupActionProvider.notifier);

  /// A fresh app over what the last one left: its files, its preferences and
  /// the system proxy.
  Future<void> launch() async {
    _transport = FakeDesktopCoreTransport()..ready();
    _launcher = _Launcher(_transport);
    service = ConcordService.test(
      DesktopCoreLifecycle(
        transport: _transport,
        launcherResolver: MutableLauncherResolver(_launcher),
      ),
      _transport,
      guard: helper?.client,
    );
    addTearDown(service.close);
    _transport.onSend = _answer;
    container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(service)),
        setupActionProvider.overrideWith(
          () => _SetupAction(authorizes: helper != null && !declines),
        ),
        systemActionProvider.overrideWith(_SystemAction.new),
        systemProxyQueueProvider.overrideWithValue(SystemProxyQueue(proxy)),
        currentProfileIdProvider.overrideWithBuild((_, _) => 1),
        networkSettingProvider.overrideWithBuild(
          (_, _) => const NetworkProps(systemProxy: true),
        ),
        profilesProvider.overrideWith(
          () => TestProfiles([
            for (var id = 1; id <= subscriptions; id++)
              Profile.normal(label: 'sub $id').copyWith(id: id),
          ]),
        ),
        setupStateProvider.overrideWith(
          (_, id) => _nullSetup.copyWith(profileId: id),
        ),
        ...overrides,
      ],
    );
    _closed = false;
    globalState.container = container;
    container.read(setupActionProvider);
    await container.read(runHeldProvider.notifier).restore();
  }

  var _engine = 'configured';
  var _port = 7890;
  var _faulty = false;

  void _answer(String raw) {
    final request = jsonDecode(raw) as ConcordJson;
    final id = request['id'];
    if (id == null) return;
    final method = request['method'] as String;
    final params = request['params'] as ConcordJson? ?? const {};
    ConcordJson? error;
    var document = '';
    switch (method) {
      case 'core.init':
        _engine = 'configured';
        _faulty = false;
      case 'engine.start':
        _engine = _faulty ? 'failed' : 'running';
      case 'engine.stop':
        _engine = 'configured';
      case 'profile.inspect' || 'profile.preview':
        final path = RegExp(
          r'"path":"([^"]*?(\d+)\.yaml)"',
        ).firstMatch(jsonEncode(params))!;
        final profile = int.parse(path.group(2)!);
        final saved = File(path.group(1)!);
        if (unreadable.contains(profile)) error = _rejected('unreadable');
        document = saved.existsSync() && saved.lengthSync() > 0
            ? saved.readAsStringSync()
            : profileText(profile);
      case 'config.apply':
        final text = File(p.join(home.path, 'config.yaml')).readAsStringSync();
        final server = RegExp(r'name:\s*"?(s\d+)').firstMatch(text)?.group(1);
        final port = RegExp(r'mixed-port:\s*(\d+)').firstMatch(text)?.group(1);
        final stops =
            stopsOverAll || stopsOver.any((profile) => server == 's$profile');
        if (stops) _engine = 'configured';
        if (stops || refused.any((profile) => server == 's$profile')) {
          error = _rejected('refused');
        } else {
          error = _listen(int.parse(port ?? '0'));
        }
        if (error == null) applied.add(server ?? 'none');
      case 'config.patch':
        error = _listen(params['mixedPort'] as int? ?? _port);
    }
    _transport.addJson({
      'jsonrpc': '2.0',
      'id': id,
      if (error != null)
        'error': error
      else
        'result': switch (method) {
          'core.hello' => {
            'protocol': 1,
            'methods': ['config.apply', 'engine.state'],
            'limits': {'maxMessage': 1 << 20},
          },
          'core.capabilities' => {
            'features': {'tun': true},
            'proxyTypes': ['ss'],
            'ruleTypes': ['MATCH'],
          },
          'profile.inspect' => {
            'config': <String, Object?>{},
            'digest': '${document.hashCode}',
            'matchRules': <Object?>[],
            'proxyGroups': 0,
          },
          'profile.preview' => {'document': document},
          'config.general' => {
            'mixedPort': _port,
            'fellBack': false,
            'selections': <String, Object?>{},
          },
          'engine.state' => {
            'sub': 1,
            'snapshot': {
              'state': _engine,
              if (_faulty && _engine == 'failed') 'faults': [_fault(_port)],
            },
          },
          'config.validate' => {'issues': <Object?>[]},
          'validate.proxies' => {'issues': <Object?>[]},
          'config.apply' => {'warnings': <Object?>[]},
          'proxy.groups' => {
            'order': <Object?>[],
            'groups': <Object?>[],
            'nodes': <Object?>[],
          },
          'provider.list' => {'providers': <Object?>[]},
          _ when method.endsWith('.watch') => {'sub': 100 + (id as int)},
          _ => <String, Object?>{},
        },
    });
  }

  /// A Core that runs keeps what it has over a port another program took; one
  /// that does not finds out as it starts.
  ConcordJson? _listen(int port) {
    _faulty = takenPorts.contains(port);
    if (_faulty && _engine == 'running') {
      _faulty = false;
      return _rejected('taken', fault: _fault(port));
    }
    _port = port;
    return null;
  }

  static ConcordJson _rejected(String message, {ConcordJson? fault}) => {
    'code': -32000,
    'message': message,
    'data': {
      'kind': 'rejected',
      'issues': [
        {
          'code': fault?['code'] ?? 'invalid_value',
          'message': message,
          'fault': ?fault,
        },
      ],
    },
  };

  static ConcordJson _fault(int port) => {
    'service': 'mixed',
    'address': '127.0.0.1:$port',
    'reason': 'address_in_use',
    'code': 'address_in_use',
    'message': 'taken',
  };

  /// Whether the system proxy is what keeps this run's traffic in.
  bool get _usesProxy => helper == null || declines;

  bool get up =>
      container.read(isStartProvider) &&
      container.read(coreStatusProvider) == CoreStatus.connected &&
      service.running;

  int? get profileId => container.read(currentProfileIdProvider);

  RecoveryPhase get phase => container.read(runRecoveryProvider).phase;

  Future<void> until(WidgetTester tester, bool Function() done) =>
      tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (!done() && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 5));
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        expect(done(), isTrue);
      });

  Future<void> wait(WidgetTester tester, Duration duration) =>
      tester.runAsync(() async {
        final deadline = DateTime.now().add(duration);
        while (DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 20));
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });

  /// Opens the app's own widgets and its Core, as [Bootstrap] does.
  Future<void> show(WidgetTester tester, {bool coreStarts = true}) async {
    _launcher.broken = !coreStarts;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: HostApp(
          navigatorKey: globalState.navigatorKey,
          home: const ProxyManager(child: CoreManager(child: SizedBox())),
        ),
      ),
    );
    await tester.runAsync(() async {
      await container.read(coreActionProvider.notifier).startCore();
      await setup.initStatus();
      container.read(initProvider.notifier).value = true;
    });
  }

  /// A subscription whose one server is named after [id].
  static String profileText(int id) =>
      'proxies: [{name: s$id, type: ss, server: a.test, port: 1}]\n'
      'rules: ["MATCH,Myntra"]\n';

  Future<void> connect(WidgetTester tester) async {
    await show(tester);
    await tester.runAsync(() => setup.setRunning(true));
    await until(tester, () => up && proxy.port == (_usesProxy ? 7890 : null));
    proxy.calls.clear();
  }

  Future<void> disconnect(WidgetTester tester) =>
      tester.runAsync(() => setup.setRunning(false));

  /// Kills the Core; [comesBack] says whether another one launches.
  void crash({bool comesBack = true}) {
    _launcher.broken = !comesBack;
    final helper = this.helper;
    if (helper != null && helper.state == 'protected') {
      helper.state = 'blocked';
    }
    _transport.disconnect(_launcher.launches);
  }

  void breakLaunches() => _launcher.broken = true;

  void mend() => _launcher.broken = false;

  Future<void> pick(WidgetTester tester, int id) => tester.runAsync(
    () async => container.read(currentProfileIdProvider.notifier).value = id,
  );

  /// Ends the app the way a kill does: nothing it would do on a quit runs.
  Future<void> kill(WidgetTester tester) async {
    if (_closed) return;
    _closed = true;
    await wait(tester, const Duration(milliseconds: 60));
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.runAsync(service.close);
    await tester.pump(const Duration(minutes: 1));
  }
}

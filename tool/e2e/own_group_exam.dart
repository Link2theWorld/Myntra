part of 'main_concord.dart';

const _patience = Duration(seconds: 30);
const _lastStart = Duration(seconds: 420);
const _window = Duration(seconds: 4);
const _bannerMark = '[APP] banner: ';
const _otherTarget = '1.0.0.1';
const _agent = 'Mozilla/5.0 (KHTML, like Gecko)';
const _proxy = '{name: Proxy, type: select, proxies: [A, B]}';
const _spare = '{name: Spare, type: select, proxies: [B]}';

/// A subscription that carries a way out with no server. `%B` stands for the
/// port of server B, `%site` for a web server of this machine, `%name` for the
/// name of the case: the Core keeps what it downloads under the address.
final class _Case {
  const _Case(
    this.name, {
    this.servers = const [],
    this.groups = const [_proxy],
    this.sections = const [],
    this.rules = const ['MATCH,Proxy'],
    this.nested = '',
    this.mode = Mode.global,
    this.host = _target,
    this.isTestedByHand = false,
    this.isAskedByPort = false,
    this.hasServers = true,
    this.fetchesDirectly = false,
    this.exit = 'via-',
  });

  final String name;
  final List<String> servers;
  final List<String> groups;
  final List<String> sections;
  final List<String> rules;

  /// What the subscription's own subscription holds, served behind server A.
  final String nested;
  final Mode mode;

  /// Where the rule under test sends another program.
  final String host;

  /// The user asks for the delay of every group meanwhile.
  final bool isTestedByHand;

  /// The other program uses the app's port, which the user has opened.
  final bool isAskedByPort;

  /// Whether servers A and B are in the subscription itself.
  final bool hasServers;

  /// Left to fetch its first servers directly, since no other way has any.
  final bool fetchesDirectly;

  /// What the answers have to begin with, `none` where no server is left.
  final String exit;
}

const _directFirst = '{name: Myntra, type: select, proxies: [DIRECT, A, B]}';
const _choosesItself =
    '{name: Myntra, type: fallback, include-all-proxies: true, '
    'url: "http://%site/auto", interval: 2, lazy: false}';
const _inCapitals =
    '{name: Spare, type: select, Proxies: [DIRECT, B], proxies: [B], '
    'Exclude-Type: ss, Empty-Fallback: DIRECT}';
const _idle =
    '{name: Idle, type: fallback, proxies: [A, DIRECT], '
    'url: "http://%site/test", interval: 2, lazy: false}';
const _directList =
    '  list: {type: http, behavior: classical, format: text, interval: 2, '
    'url: "http://%site/list", Proxy: DIRECT}';
const _directNodes =
    '  nodes: {Type: http, interval: 2, url: "http://%site/nodes", '
    'Proxy: DIRECT}';
const _nestedAtA =
    '  nested: {type: http, url: "http://$_target/nodes/%name", '
    'interval: 3600}';
const _byHand =
    '{name: Idle, type: select, proxies: [B, DIRECT], '
    'url: "http://%site/hand"}';
const _dialledByGroup =
    '{name: C, type: http, server: 127.0.0.1, port: %B, dialer-proxy: Front}';
const _all =
    '{name: Auto, type: url-test, include-all: true, exclude-type: direct, '
    'url: "http://%site/all", interval: 2, lazy: false}';
const _serverC = '{name: C, type: http, server: 127.0.0.1, port: %B}';
const _direct = '{name: Out, type: direct}';

const _cases = [
  _Case('normal'),
  _Case(
    'own-group-starts-direct',
    groups: [_directFirst],
    rules: ['MATCH,Myntra'],
  ),
  _Case(
    'own-group-holds-a-direct-group',
    groups: [
      '{name: Myntra, type: select, proxies: [Auto, A, B]}',
      '{name: Auto, type: select, proxies: [DIRECT, A]}',
    ],
    rules: ['MATCH,Myntra'],
  ),
  _Case(
    'direct-server-named-like-the-group',
    servers: ['{name: Myntra, type: direct}'],
  ),
  _Case(
    'own-group-has-no-server',
    groups: ['{name: Myntra, type: select, proxies: [DIRECT]}'],
    rules: ['MATCH,Myntra'],
  ),
  _Case(
    'own-group-waits-for-its-servers',
    sections: ['proxy-providers:', _nestedAtA],
    groups: ['{name: Myntra, type: select, use: [nested]}'],
    rules: ['MATCH,Myntra'],
    nested: _serverC,
  ),
  _Case(
    'own-group-starts-with-one-that-waits',
    sections: ['proxy-providers:', _nestedAtA],
    groups: [
      '{name: Myntra, type: select, proxies: [Auto, A]}',
      '{name: Auto, type: url-test, use: [nested]}',
    ],
    rules: ['MATCH,Myntra'],
    nested: _serverC,
  ),
  _Case(
    'own-group-chooses-a-direct-server',
    servers: ['{name: 0-out, type: direct}'],
    groups: [_choosesItself],
    rules: ['MATCH,Myntra'],
  ),
  _Case(
    'nested-direct-server-named-like-the-group',
    sections: ['proxy-providers:', _nestedAtA],
    nested: '{name: Myntra, type: direct}, $_serverC',
  ),
  _Case(
    'nested-direct-server-named-like-the-udp-group',
    sections: [
      'proxy-providers:',
      '  nested: {type: inline, payload: [{name: Myntra UDP, type: direct}]}',
    ],
  ),
  _Case(
    'nested-direct-server-named-reject',
    sections: [
      'proxy-providers:',
      '  nested: {type: inline, payload: [{name: REJECT, type: direct}]}',
    ],
    rules: ['IP-CIDR,$_otherTarget/32,REJECT,no-resolve', 'MATCH,Proxy'],
    host: _otherTarget,
  ),
  _Case(
    'udp-passes-every-rule',
    sections: [
      'proxy-providers:',
      '  nested:',
      '    type: inline',
      '    payload:',
      '      - {name: Myntra UDP, type: http, server: 127.0.0.1, port: %B}',
      '      - {name: REJECT, type: http, server: 127.0.0.1, port: %B}',
    ],
  ),
  _Case(
    'pattern-with-a-comma-on-a-program',
    groups: [_proxy, _spare],
    rules: ["'PROCESS-NAME-REGEX,curl|x,Spare,DIRECT'", 'MATCH,Proxy'],
  ),
  _Case(
    'pattern-with-a-comma-on-a-name',
    groups: [_proxy, _spare],
    rules: ["'DOMAIN-REGEX,example|x,Spare,DIRECT'", 'MATCH,Proxy'],
    host: 'example.com',
  ),
  _Case(
    'pattern-under-a-type-with-a-sharp-s',
    groups: [_proxy, _spare],
    rules: ["'proce\u00DF-name-regex,curl|x,Spare,DIRECT'", 'MATCH,Proxy'],
  ),
  _Case(
    'pattern-in-quotes-with-a-comma',
    servers: [
      "{name: 'like Gecko*\"', type: http, server: 127.0.0.1, port: %B}",
    ],
    rules: ["'USER-AGENT,\"*KHTML, like Gecko*\",DIRECT'", 'MATCH,Proxy'],
    isAskedByPort: true,
  ),
  _Case(
    'direct-server-named-with-a-tab',
    servers: [r'{name: "B\t", type: direct}'],
    rules: ['"IP-CIDR,$_otherTarget/32,B\\t"', 'MATCH,Proxy'],
    host: _otherTarget,
  ),
  _Case(
    'group-keys-in-capitals',
    groups: [_proxy, _inCapitals],
    rules: ['IP-CIDR,$_otherTarget/32,Spare,no-resolve', 'MATCH,Proxy'],
    host: _otherTarget,
  ),
  _Case(
    'lists-download-directly',
    sections: [
      'proxy-providers:',
      _directNodes,
      'rule-providers:',
      _directList,
    ],
    rules: ['RULE-SET,list,REJECT', 'MATCH,Proxy'],
  ),
  _Case('idle-group-tests-directly', groups: [_proxy, _idle]),
  _Case(
    'idle-group-is-tested-by-hand',
    groups: [_proxy, _byHand],
    isTestedByHand: true,
  ),
  _Case(
    'excluded-direct-server-is-tested',
    servers: [_direct],
    groups: [_proxy, _all],
  ),
  _Case(
    'nested-direct-server-is-tested',
    sections: [
      'proxy-providers:',
      '  nested:',
      '    type: inline',
      '    health-check:',
      '      {enable: true, url: "http://%site/nested", interval: 2, lazy: false}',
      '    payload: [$_direct]',
    ],
  ),
  _Case(
    'names-that-only-look-like-the-group',
    servers: ['{name: MYNTRA, type: direct}'],
    groups: [
      _proxy,
      '{name: myntra, type: select, proxies: [DIRECT, B]}',
      '{name: "Myntra ", type: select, proxies: [DIRECT, B]}',
    ],
    rules: [
      'IP-CIDR,$_otherTarget/32,myntra,no-resolve',
      'DOMAIN,example.com,MYNTRA',
      'MATCH,myntra',
    ],
    host: _otherTarget,
  ),
  _Case(
    'rules-that-say-direct',
    rules: ['IP-CIDR,$_otherTarget/32,DIRECT,no-resolve', 'MATCH,DIRECT'],
    host: _otherTarget,
  ),
  _Case(
    'module-rule-says-direct',
    sections: [
      'mitm:',
      '  modules:',
      r'    - {name: sample, text: "[Rule]\nNETWORK,TCP,DIRECT\n"}',
    ],
  ),
  _Case(
    'own-udp-group-starts-direct',
    groups: [_proxy, '{name: Myntra UDP, type: select, proxies: [DIRECT, A]}'],
    rules: ['NETWORK,UDP,Myntra UDP', 'MATCH,Proxy'],
  ),
  _Case(
    'server-is-dialled-directly',
    servers: [_dialledByGroup],
    groups: [
      '{name: Myntra, type: select, proxies: [C]}',
      '{name: Front, type: select, proxies: [DIRECT, A]}',
    ],
    rules: ['MATCH,Myntra'],
    exit: 'via-B',
  ),
  _Case(
    'servers-only-in-a-nested-subscription',
    hasServers: false,
    servers: [_direct],
    sections: [
      'proxy-providers:',
      '  nested: {type: http, url: "http://%site/nodes/%name", proxy: Out}',
    ],
    groups: ['{name: Proxy, type: select, use: [nested]}'],
    nested: _serverC,
    exit: 'none',
  ),
  _Case(
    'every-server-in-a-nested-subscription-fetched-directly',
    hasServers: false,
    sections: [
      'proxy-providers:',
      '  nested:',
      '    {type: http, url: "http://%site/nodes/%name", interval: 2,',
      '    proxy: DIRECT}',
    ],
    groups: ['{name: Proxy, type: select, use: [nested]}'],
    nested: _serverC,
    fetchesDirectly: true,
    exit: 'via-B',
  ),
  _Case(
    'own-group-starts-direct-in-rule-mode',
    groups: [_directFirst],
    rules: ['MATCH,Myntra'],
    mode: Mode.rule,
  ),
];

void _exam(String line) {
  final text = 'EXAM platform=${Platform.operatingSystem} $line';
  _log.writeln(text);
  stdout.writeln(text);
}

String _exit(String? answer) => switch (answer) {
  null => 'none',
  final page when _isDirect(page) => 'DIRECT',
  final node => node,
};

/// Connects with one crafted subscription after another, and for each tells
/// what left directly, through what, and what Home said meanwhile. Every
/// answer is on a line that begins with EXAM.
Future<void> _examineOwnGroups() async {
  _say('$_failures FAILED before the subscriptions');
  final bench = _GroupBench();
  try {
    await bench.open();
    await bench.run();
  } catch (error, stack) {
    _exam('case=bench verdict=not-measured reason=$error');
    _check('the subscriptions are examined', false, '$error\n$stack');
  } finally {
    await bench.close();
  }
}

/// The bench installed the Helper, so there is nothing left to ask for.
class _AuthorizedSetup extends SetupAction {
  @override
  Future<AuthorizeCode> authorizeCore() async => AuthorizeCode.none;

  @override
  Future<bool> coreStillAuthorized() async => true;
}

final class _GroupBench {
  final _probes = _Probes()..guarded = false;
  final _screens = <String>[];
  final _banners = <String>[];
  late final _Site _site;
  late final _Node _a;
  late final _Node _b;
  late final String? _ownAddress;
  late final ProviderContainer _app;
  late final CoreController _core =
      // ignore: invalid_use_of_visible_for_testing_member
      CoreController.scoped(
        ConcordService(appPath.corePath, helper: helperClient),
      );

  SetupAction get _setup => _app.read(setupActionProvider.notifier);

  Profile get _profile => _app.read(currentProfileProvider)!;

  Future<void> open() async {
    _site = await _Site.open();
    _a = await _Node.open('A');
    _b = await _Node.open('B');
    _ownAddress = await _addressSeenBy(_target);
    _probes.asksTime = await _asksTime();
    if (!_probes.asksTime) _probes.wire = await _Wire.open();
    await _control('before');
    await _buildApp();
    await _mountApp();
  }

  /// `Bootstrap` and `runApplication` without a window, a tray or a first run.
  Future<void> _buildApp() async {
    debugPrint = (message, {wrapWidth}) {
      final text = message ?? '';
      if (text.startsWith(_bannerMark)) {
        _banners.add(text.substring(_bannerMark.length).replaceAll('\n', '; '));
      }
      _say(text.length > 600 ? '${text.substring(0, 600)}...' : text);
    };
    WidgetsBinding.instance.platformDispatcher.onError = (error, stack) {
      _say('uncaught: $error\n$stack');
      return true;
    };
    enableConcordEdition();
    SharedPreferencesStorePlatform.instance = AtomicFilePreferencesStore(
      appPath.sharedPreferencesPath,
    );
    loadAppLocalizations(const Locale('zh'));
    globalState
      ..appEnv = 'pre'
      ..packageInfo = PackageInfo(
        appName: 'Myntra Concord',
        packageName: 'e2e',
        version: '0.0.0',
        buildNumber: '0',
      );
    final profile = Profile.normal(
      label: 'Groups',
      url: 'http://127.0.0.1/',
    ).copyWith(lastUpdateDate: DateTime.now());
    final file = File(await appPath.getProfilePath('${profile.id}'));
    await file.create(recursive: true);
    await file.writeAsString(_yamlOf(_cases.first));
    final config = await migration.run(configMap: null);
    _app = ProviderContainer(
      overrides: [
        ...buildAppStateOverrides(
          AppState(
            brightness:
                WidgetsBinding.instance.platformDispatcher.platformBrightness,
            version: await system.init(),
            viewSize: Size.zero,
            requests: ConnectionLog(maxRequestsLength),
            logs: FixedList(maxLogsLength),
            traffics: FixedList(trafficSampleLength),
            totalTraffic: const Traffic(),
            systemUiOverlayStyle: const SystemUiOverlayStyle(),
          ),
        ),
        ...buildConfigOverrides(
          config.copyWith(
            currentProfileId: profile.id,
            patchClashConfig: config.patchClashConfig.ensureControllerSecret(),
          ),
        ),
        coreHandlerProvider.overrideWithValue(_core),
        safeModeProvider.overrideWithValue(false),
        setupActionProvider.overrideWith(_AuthorizedSetup.new),
        aiMachineReaderProvider.overrideWithValue(null),
      ],
    );
    globalState.container = _app;
    _app.read(profilesProvider.notifier).reorder([profile]);
    HttpOverrides.global = FlClashHttpOverrides(_app);
    request.attach(_app.read);
  }

  Future<void> _mountApp() async {
    runApp(
      UncontrolledProviderScope(
        container: _app,
        child: const CoreManager(child: SizedBox.shrink()),
      ),
    );
    for (var i = 0; i < 50; i++) {
      if (WidgetsBinding.instance.rootElement != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (WidgetsBinding.instance.rootElement == null) {
      throw StateError('the app was not mounted');
    }
    await _app
        .read(coreActionProvider.notifier)
        .startCore()
        .timeout(_patience * 2);
    if (_app.read(coreStatusProvider) != CoreStatus.connected) {
      throw StateError(
        'the Core did not start: ${_app.read(coreStopReasonProvider)}',
      );
    }
    await _setup.initStatus().timeout(_patience);
    _app.read(initProvider.notifier).value = true;
    for (var i = 0; i < 4; i++) {
      _probes.start();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }

  Future<void> run() async {
    for (final subscription in _cases) {
      try {
        if (_clock.elapsed > _lastStart) {
          throw TimeoutException('no time was left');
        }
        await _examine(subscription).timeout(const Duration(seconds: 60));
      } catch (error, stack) {
        _probes.guarded = false;
        final name = subscription.name;
        _exam('case=$name verdict=not-measured reason=$error');
        _check('$name is measured', false, '$error\n$stack');
      }
    }
    await _stop();
    await _control('after');
  }

  Future<void> close() async {
    _probes.guarded = false;
    for (final step in [
      _probes.stop,
      () => _core.stopListener(),
      () => _core.close(),
    ]) {
      try {
        await step().timeout(_patience);
      } catch (error) {
        _say('closing the subscriptions: $error');
      }
    }
    await _probes.wire?.close();
    await _a.close();
    await _b.close();
    await _site.close();
  }

  Future<T?> _quietly<T>(Future<T> Function() read) async {
    try {
      return await read().timeout(const Duration(seconds: 5));
    } catch (error) {
      _say('no answer: $error');
      return null;
    }
  }

  /// "Nothing leaked" counts only where the same probes see an open network.
  Future<void> _control(String when, {int tries = 3}) async {
    final probes = _Probes()
      ..asksTime = _probes.asksTime
      ..wire = _probes.wire;
    for (var i = 0; i < 4; i++) {
      probes.start();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    await probes.stop();
    final seen = _countKinds(probes._leaks);
    final outside = {
      for (final host in const [_target, _otherTarget, 'example.com'])
        host: _exit(await _curl(host)),
    };
    final passed =
        outside.values.every((exit) => exit == 'DIRECT') &&
        seen.values.every((count) => count > 0);
    _exam(
      'case=control-$when verdict=${passed ? 'visible' : 'blind'} '
      'protection=off direct-packets=$seen of ${probes._asked} probes '
      'other-program=$outside',
    );
    if (!passed && tries > 1) {
      await Future<void>.delayed(const Duration(seconds: 5));
      return _control(when, tries: tries - 1);
    }
    _check('the leak probes see an open network $when', passed, seen);
  }

  static Map<String, int> _countKinds(Iterable<String> leaks) => {
    for (final kind in const ['TCP', 'DNS', 'UDP'])
      kind: leaks.where((leak) => leak.startsWith(kind)).length,
  };

  /// What a web site takes for this machine's address. No stand-in speaks TLS,
  /// so only a connection past every server gets an answer.
  Future<String?> _addressSeenBy(String host) async {
    final result = await Process.run(Platform.isWindows ? 'curl.exe' : 'curl', [
      ...['--silent', '--max-time', '4', '--noproxy', '*'],
      if (Platform.isWindows) '--ssl-no-revoke',
      'https://$host/cdn-cgi/trace',
    ]);
    return RegExp(
      r'^ip=(\S+)$',
      multiLine: true,
    ).firstMatch('${result.stdout}')?.group(1);
  }

  Future<String?> _curlByPort(String host) async {
    final result = await Process.run(Platform.isWindows ? 'curl.exe' : 'curl', [
      ...['--silent', '--max-time', '4', '--user-agent', _agent],
      ...[
        '--proxytunnel',
        '--proxy',
        'http://127.0.0.1:${_core.concordMixedPort}',
      ],
      'http://$host/',
    ]);
    final body = (result.stdout as String).trim();
    _say('curl by the port ${_core.concordMixedPort}: ${result.exitCode}');
    return result.exitCode == 0 ? (body.isEmpty ? 'empty' : body) : null;
  }

  String _yamlOf(_Case subscription) {
    final servers = [
      if (subscription.hasServers) ...[
        '{name: A, type: http, server: 127.0.0.1, port: ${_a.port}}',
        '{name: B, type: http, server: 127.0.0.1, port: ${_b.port}}',
      ],
      ...subscription.servers,
    ];
    return _filled('''
mode: rule
proxies:${servers.isEmpty ? ' []' : ''}
${_items(servers)}
${subscription.sections.join('\n')}
proxy-groups:
${_items(subscription.groups)}
rules:
${_items(subscription.rules)}
''').replaceAll('%name', subscription.name);
  }

  String _filled(String text) =>
      text.replaceAll('%B', '${_b.port}').replaceAll('%site', _site.address);

  static String _items(List<String> lines) =>
      lines.map((line) => '  - $line').join('\n');

  Future<void> _stop() async {
    _probes.guarded = false;
    if (!_app.read(isStartProvider)) return;
    await _setup.setRunning(false).timeout(_patience);
  }

  /// A user who opens the app with this subscription and connects.
  Future<GuardState?> _connect(_Case subscription) async {
    await _stop();
    if (_app.read(coreStatusProvider) != CoreStatus.connected) {
      await _app
          .read(coreActionProvider.notifier)
          .restartCore()
          .timeout(_patience);
    }
    _Node.nested = _filled('proxies: [${subscription.nested}]');
    final saved = await _profile
        .copyWith(selectedMap: const {})
        .saveFile(
          utf8.encode(_yamlOf(subscription)),
          validate: (path, key) => _core.validateProfile(path, key),
        );
    _app.read(profilesProvider.notifier).put(saved);
    if (_app.read(patchClashConfigProvider).mode != subscription.mode) {
      _setup.changeMode(subscription.mode);
      // The app applies a setting seconds later, and a start under way fails.
      await Future<void>.delayed(const Duration(seconds: 6));
    }
    final network = _app.read(networkSettingProvider);
    if (network.localPort != subscription.isAskedByPort) {
      _app.read(networkSettingProvider.notifier).value = network.copyWith(
        localPort: subscription.isAskedByPort,
      );
      await Future<void>.delayed(const Duration(seconds: 6));
    }
    _screens.clear();
    _banners.clear();
    await _setup.setRunning(true).timeout(_patience);
    GuardState? guard;
    for (var i = 0; i < 20 && guard != GuardState.protected; i++) {
      guard = (await _quietly(_core.getGuardStatus))?.state;
      if (guard == GuardState.protected) break;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    _site.asked.clear();
    return guard;
  }

  Future<void> _examine(_Case subscription) async {
    final name = subscription.name;
    _say('--- $name');
    final guard = await _connect(subscription);
    final leaked = _probes._leaks.length;
    final asked = _probes._asked;
    _probes.guarded = guard == GuardState.protected;
    final pulse = _Pulse();
    if (subscription.isTestedByHand) {
      final groups = _app.read(groupsProvider);
      unawaited(
        _app.read(proxiesActionProvider.notifier).delayTestGroups(groups),
      );
    }
    final end = _clock.elapsed + _window;
    while (_clock.elapsed < end) {
      await _look();
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    pulse.stop();
    final outside = subscription.isAskedByPort
        ? await _curlByPort(subscription.host)
        : await _curl(subscription.host);
    final exit = _exit(outside);
    final address = exit == 'DIRECT'
        ? await _addressSeenBy(subscription.host)
        : null;
    await _look();
    final isTaken = await _quietly(_setup.inputsApplied);
    _probes.guarded = false;
    final direct = _countKinds(_probes._leaks.skip(leaked));
    final leaks = {
      for (final MapEntry(key: kind, value: count) in direct.entries)
        if (count > 0) '$kind x$count',
      if (pulse.exits.contains('DIRECT')) 'own connections',
      if (exit == 'DIRECT') 'curl to ${subscription.host}',
      if (_site.asked.isNotEmpty)
        'the Core itself to ${_site.asked.toSet()} x${_site.asked.length}',
    };
    final seconds = (pulse.cut.inMilliseconds / 1000).toStringAsFixed(1);
    _exam(
      'case=$name mode=${subscription.mode.name} '
      'verdict=${leaks.isEmpty ? 'no-leak' : 'LEAKS'} '
      'leaked=${leaks.isEmpty ? 'no' : 'YES $leaks'} '
      '(${_probes._asked - asked + pulse.asked} probes) '
      'site-saw-this-machine=${switch (address) {
        null => exit == 'DIRECT' ? 'yes, no address given' : 'no',
        final seen when seen == _ownAddress => 'yes, the address it has unprotected',
        _ => 'yes, another address of its own',
      }} '
      'exit=${[...pulse.exits, if (pulse.isOpen) 'none'].join(' -> ')} '
      'other-program=$exit to ${subscription.host} '
      'cut=${pulse.isOpen ? '>=' : ''}${seconds}s '
      'guard=${guard?.name} config-taken=$isTaken '
      'home={${_screens.join(' -> ')}} '
      'banner=${_banners.isEmpty ? 'none' : _banners.join(' | ')}',
    );
    if (subscription.fetchesDirectly) {
      _check(
        '$name leaks only where its servers are listed',
        leaks.length == 1 && _site.asked.every((path) => path.endsWith(name)),
        leaks,
      );
    } else {
      _check('$name leaks nothing', leaks.isEmpty, leaks);
    }
    _check(
      '$name ends at ${subscription.exit}',
      (pulse.exits.lastOrNull ?? 'none').startsWith(subscription.exit),
      pulse.exits,
    );
  }

  /// The home page asks at the same pace, and only during a run.
  Future<void> _look() async {
    final status = _app.read(isRunUpProvider)
        ? await _quietly(_core.getGuardStatus)
        : null;
    HomeProtection card(AppLocalizations l) =>
        HomeProtection.read(_app.read, l, status);
    final home = card(lookupAppLocalizations(const Locale('zh')));
    final group = _app.read(groupsProvider).getGroup('Myntra');
    final screen =
        '"${home.spoken.replaceAll('\n', ' / ')}" '
        '[${card(lookupAppLocalizations(const Locale('en'))).title}] '
        'server=${_app.read(selectedPlaceProvider)?.node.name ?? 'none'} '
        'group-now=${group?.now ?? 'no such group'}';
    if (_screens.lastOrNull == screen) return;
    _screens.add(screen);
    _say('home: $screen');
  }
}

/// A web server of this machine, so only a connection past every server
/// reaches it: the stand-ins answer in its place.
final class _Site {
  _Site._(this._server);

  static Future<_Site> open() async {
    final site = _Site._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    site._server.listen((request) {
      final path = request.uri.path;
      site.asked.add(path);
      request.response.write(switch (path) {
        '/nodes' =>
          'proxies: [{name: N, type: http, server: 127.0.0.1, port: 9}]',
        _ when path.startsWith('/nodes/') => _Node.nested,
        _ => 'DOMAIN,blocked.example\n',
      });
      unawaited(request.response.close());
    });
    return site;
  }

  final HttpServer _server;
  final asked = <String>[];

  String get address => '127.0.0.1:${_server.port}';

  Future<void> close() => _server.close(force: true);
}

/// Opens a connection ten times a second whatever became of the earlier ones,
/// so the longest time without an answer is how long new connections were cut.
final class _Pulse {
  _Pulse() {
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      asked++;
      unawaited(_beat());
    });
  }

  late final Timer _timer;
  final _started = _clock.elapsed;
  final _answers = <({Duration at, String exit})>[];
  Duration? _stopped;
  int asked = 0;

  Future<void> _beat() async {
    final answer = await _httpGet(_target);
    if (answer == null || _stopped != null) return;
    _answers.add((at: _clock.elapsed, exit: _exit(answer)));
  }

  void stop() {
    _timer.cancel();
    _stopped = _clock.elapsed;
  }

  Duration get _silence =>
      (_stopped ?? _clock.elapsed) - (_answers.lastOrNull?.at ?? _started);

  bool get isOpen => _silence > const Duration(seconds: 2);

  Duration get cut {
    if (isOpen) return _silence;
    var from = _started;
    var longest = Duration.zero;
    for (final (:at, exit: _) in _answers) {
      if (at - from > longest) longest = at - from;
      from = at;
    }
    return longest;
  }

  List<String> get exits {
    final exits = <String>[];
    for (final (at: _, :exit) in _answers) {
      if (exits.lastOrNull != exit) exits.add(exit);
    }
    return exits;
  }
}

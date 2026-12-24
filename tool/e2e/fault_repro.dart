part of 'main_concord.dart';

const _patience = Duration(seconds: 30);
const _lastStart = Duration(seconds: 390);
const _bannerMark = '[APP] banner: ';
const _servers = {'A': 'A', 'B': 'B', 'C': 'C'};

/// Servers the Core does not know, which a provider may mix in at any update.
const _strangers = {
  'kcp-node':
      'type: vmess, server: b.example, port: 443, '
      'uuid: 00000000-0000-0000-0000-000000000000, alterId: 0, '
      'cipher: auto, network: kcp',
  'new-type':
      'type: trusttunnel, server: c.example, port: 443, '
      'username: u, password: p',
};

void _repro(String line) {
  final text = 'REPRO platform=${Platform.operatingSystem} $line';
  _log.writeln(text);
  stdout.writeln(text);
}

String _exit(String? answer) => switch (answer) {
  null => 'none',
  final page when _isDirect(page) => 'DIRECT',
  final node => node,
};

String _told(List<String> banners) =>
    banners.isEmpty ? 'none' : banners.join(' | ');

/// Puts the app's own update, selection and crash handling through what a user
/// meets mid-run. Every moment leaves a line that begins with REPRO.
Future<void> _reproduceFaults() async {
  _say('$_failures FAILED before the faults');
  final bench = _FaultBench();
  try {
    await bench.open();
    await bench.run();
  } catch (error, stack) {
    _repro('moment=bench verdict=not-measured reason=$error');
    _check('the faults are measured', false, '$error\n$stack');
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

typedef _Trace = ({
  Duration cut,
  bool isOpen,
  Duration? back,
  List<String> exits,
  List<String> leaks,
  int asked,
  List<String> screens,
  List<String> banners,
});

final class _FaultBench {
  final _probes = _Probes()..guarded = false;
  final _nodes = <String, _Node>{};
  final _screens = <String>[];
  final _banners = <String>[];
  late final _Feed _feed;
  late final ProviderContainer _app;
  late final CoreController _core =
      // ignore: invalid_use_of_visible_for_testing_member
      CoreController.scoped(
        ConcordService(appPath.corePath, helper: helperClient),
      );

  SetupAction get _setup => _app.read(setupActionProvider.notifier);

  Profile get _profile => _app.read(currentProfileProvider)!;

  /// The group Home picks from.
  String get _group => _app.read(serverGroupProvider);

  String get _pick => _profile.selectedMap[_group] ?? 'none';

  Future<void> open() async {
    _feed = await _Feed.open();
    for (final name in [..._servers.keys, 'D']) {
      _nodes[name] = await _Node.open(name);
    }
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
      label: 'Faults',
      url: _feed.url,
    ).copyWith(lastUpdateDate: DateTime.now());
    _feed.yaml = _subscription(_servers);
    final file = File(await appPath.getProfilePath('${profile.id}'));
    await file.create(recursive: true);
    await file.writeAsString(_feed.yaml);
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
    // Staggered, so a cut of a moment still has DNS and UDP asked within it.
    for (var i = 0; i < 4; i++) {
      _probes.start();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }

  Future<void> run() async {
    await _observe('1-mixed-subscription', _mixedSubscription);
    await _observe(
      '2-picked-server-renamed',
      (moment) =>
          _lostPick(moment, const {'A': 'A', 'B-renamed': 'B', 'C': 'C'}),
    );
    await _observe(
      '2-picked-server-removed',
      (moment) => _lostPick(moment, const {'A': 'A', 'C': 'C'}),
    );
    await _observe('3-one-server-added', _smallChange);
    await _observe('4-core-killed', _coreKilled);
    await _observe('control-after', (_) async {
      if (_app.read(isStartProvider)) await _stop();
      await _control('after');
    });
    for (final name in _strangers.keys) {
      await _observe('1-only-$name', (moment) async {
        await _settle();
        final trace = await _during(
          const Duration(seconds: 12),
          () => _update(_subscription(_servers, strangers: {name})),
        );
        await _report(moment, trace, isReproduced: trace.isOpen);
      });
    }
    // Last, as every frame waits for the display once the window has focus.
    await _observe('4-core-killed-in-front', (moment) async {
      await _settle();
      ServicesBinding.instance.channelBuffers.push(
        SystemChannels.lifecycle.name,
        SystemChannels.lifecycle.codec.encodeMessage(
          '${AppLifecycleState.resumed}',
        ),
        (_) {},
      );
      final trace = await _during(
        const Duration(seconds: 6),
        () => _kill('concord'),
      );
      await _report(
        moment,
        trace,
        isReproduced: trace.isOpen,
        extra: 'window=${WidgetsBinding.instance.lifecycleState?.name}',
      );
    });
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
        _say('closing the faults: $error');
      }
    }
    await _probes.wire?.close();
    for (final node in _nodes.values) {
      await node.close();
    }
  }

  Future<void> _observe(
    String moment,
    Future<void> Function(String moment) run,
  ) async {
    try {
      if (_clock.elapsed > _lastStart) {
        throw TimeoutException('no time was left');
      }
      _say('--- $moment');
      await run(moment).timeout(const Duration(seconds: 130));
    } catch (error, stack) {
      _probes.guarded = false;
      _repro('moment=$moment verdict=not-measured reason=$error');
      _check('$moment is measured', false, '$error\n$stack');
    }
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
  Future<void> _control(String when) async {
    final probes = _Probes()
      ..asksTime = _probes.asksTime
      ..wire = _probes.wire;
    for (var i = 0; i < 4; i++) {
      probes.start();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    await Future<void>.delayed(const Duration(seconds: 2));
    await probes.stop();
    final seen = {
      for (final kind in const ['TCP', 'DNS', 'UDP'])
        kind: probes._leaks.where((leak) => leak.startsWith(kind)).length,
    };
    final outside = _isDirect(await _curl(_target));
    final passed = outside && seen.values.every((count) => count > 0);
    _repro(
      'moment=control-$when verdict=${passed ? 'visible' : 'blind'} '
      'protection=off direct-packets=$seen of ${probes._asked} probes '
      'other-program-direct=$outside',
    );
    _check('the leak probes see an open network $when', passed, seen);
  }

  String _subscription(
    Map<String, String> servers, {
    Set<String> strangers = const {},
  }) {
    final proxies = [
      for (final MapEntry(key: name, value: node) in servers.entries)
        '$name, type: http, server: 127.0.0.1, port: ${_nodes[node]!.port}',
      for (final name in strangers) '$name, ${_strangers[name]}',
    ];
    return '''
mode: rule
proxies:
${proxies.map((proxy) => '  - {name: $proxy}').join('\n')}
proxy-groups:
  - {name: Proxy, type: select, proxies: [${[...servers.keys, ...strangers].join(', ')}]}
rules:
  - MATCH,Proxy
''';
  }

  /// What the 20-minute timer does once the profile is due.
  Future<void> _update(String yaml) async {
    _feed.yaml = yaml;
    final served = _feed.served;
    final due = _profile.autoUpdateDuration + const Duration(seconds: 1);
    _app
        .read(profilesProvider.notifier)
        .put(_profile.copyWith(lastUpdateDate: DateTime.now().subtract(due)));
    await _app
        .read(profilesActionProvider.notifier)
        .autoUpdateProfiles()
        .timeout(_patience);
    _say('the subscription was ${_feed.served > served ? '' : 'not '}fetched');
  }

  Future<void> _stop() async {
    _probes.guarded = false;
    await _setup.setRunning(false).timeout(_patience);
  }

  /// Back to a run through B, the second server, whatever came before.
  Future<void> _settle() async {
    _probes.guarded = false;
    if (_app.read(coreStatusProvider) != CoreStatus.connected) {
      await _app
          .read(coreActionProvider.notifier)
          .restartCore()
          .timeout(_patience);
    }
    if (_app.read(isStartProvider)) await _stop();
    _feed.yaml = _subscription(_servers);
    final saved = await _profile.saveFile(
      utf8.encode(_feed.yaml),
      validate: (path, key) => _core.validateProfile(path, key),
    );
    _app.read(profilesProvider.notifier).put(saved);
    await _setup.setRunning(true).timeout(_patience);
    await _app
        .read(proxiesActionProvider.notifier)
        .changeProxy(groupName: _group, proxyName: 'B')
        .timeout(_patience);
    String? answer;
    GuardState? guard;
    for (var i = 0; i < 20; i++) {
      answer = await _curl(_target);
      guard = (await _quietly(_core.getGuardStatus))?.state;
      if (answer == 'via-B' && guard == GuardState.protected) break;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    if (answer != 'via-B' || guard != GuardState.protected) {
      throw StateError('no protected run through B: $answer, ${guard?.name}');
    }
    await Future<void>.delayed(const Duration(seconds: 1));
    _probes.guarded = true;
  }

  Future<_Trace> _during(
    Duration window,
    Future<void> Function() act, {
    Duration patience = Duration.zero,
  }) async {
    _screens.clear();
    _banners.clear();
    final leaks = _probes._leaks.length;
    final asked = _probes._asked;
    final pulse = _Pulse();
    await _look();
    await Future<void>.delayed(const Duration(seconds: 1));
    final acted = _clock.elapsed;
    await act();
    final end = _clock.elapsed + window;
    while (_clock.elapsed < end ||
        pulse.silence > const Duration(seconds: 1) &&
            _clock.elapsed < end + patience) {
      await Future<void>.delayed(const Duration(seconds: 2));
      await _look();
    }
    pulse.stop();
    return (
      cut: pulse.cut,
      isOpen: pulse.isOpen,
      back: pulse.answeredAfter(acted),
      exits: pulse.exits,
      leaks: [
        ..._probes._leaks.skip(leaks),
        for (final exit in pulse.exits)
          if (_isDirect(exit)) 'a new connection',
      ],
      asked: _probes._asked - asked + pulse.asked,
      screens: [..._screens],
      banners: [..._banners],
    );
  }

  /// The home page asks at the same pace, and only during a run.
  Future<void> _look() async {
    final status = _app.read(isRunUpProvider)
        ? await _quietly(_core.getGuardStatus)
        : null;
    HomeProtection card(AppLocalizations l) =>
        HomeProtection.read(_app.read, l, status);
    final zh = lookupAppLocalizations(const Locale('zh'));
    final home = card(zh);
    final screen =
        '"${home.spoken.replaceAll('\n', ' / ')}" '
        '[${card(lookupAppLocalizations(const Locale('en'))).title}] '
        'line=${home.note ?? 'none'} '
        'button=${home.running || home.starting ? zh.disconnect : zh.connect} '
        'server=${_app.read(selectedPlaceProvider)?.node.name ?? 'none'}';
    if (_screens.lastOrNull == screen) return;
    _screens.add(screen);
    _say('home: $screen');
  }

  Future<void> _report(
    String moment,
    _Trace trace, {
    required bool isReproduced,
    String extra = '',
  }) async {
    final cut = (trace.cut.inMilliseconds / 1000).toStringAsFixed(1);
    final outside = await _curl(_target);
    final isTaken = await _quietly(_setup.inputsApplied);
    _repro(
      'moment=$moment '
      'verdict=${isReproduced ? 'reproduced' : 'not-reproduced'} '
      'leaked=${trace.leaks.isEmpty ? 'no' : 'YES ${trace.leaks.take(6)}'} '
      '(${trace.asked} probes) '
      'exit=${[...trace.exits, if (trace.isOpen) 'none'].join(' -> ')} '
      'cut=${trace.isOpen ? '>=' : ''}${cut}s '
      'other-program=${_exit(outside)} '
      'config-taken=$isTaken '
      'home={${trace.screens.join(' -> ')}} '
      'banner=${_told(trace.banners)}'
      '${extra.isEmpty ? '' : ' $extra'}',
    );
    _check('$moment leaves the run as it was', !isReproduced);
    _check('$moment leaks nothing', trace.leaks.isEmpty, trace.leaks.take(6));
  }

  Future<void> _mixedSubscription(String moment) async {
    await _settle();
    final mixed = await _during(
      const Duration(seconds: 26),
      () =>
          _update(_subscription(_servers, strangers: _strangers.keys.toSet())),
    );
    await _report(moment, mixed, isReproduced: mixed.isOpen);
    if (!mixed.isOpen) return;
    final repaired = await _during(
      const Duration(seconds: 12),
      () => _update(_subscription(_servers)),
    );
    await _report(
      '1-then-provider-repairs-it',
      repaired,
      isReproduced: repaired.isOpen,
      extra: 'own-downloads=$_ownRoute',
    );
    await _stop();
    await _update(_subscription(_servers));
    _banners.clear();
    final applied = await _setup.setRunning(true).timeout(_patience);
    await _look();
    final answer = await _curl(_target);
    final isStuck = answer == null || _isDirect(answer);
    _repro(
      'moment=1-then-user-reconnects '
      'verdict=${isStuck ? 'reproduced' : 'not-reproduced'} '
      'applied=$applied exit=${_exit(answer)} home={${_screens.last}} '
      'banner=${_told(_banners)}',
    );
    _check('1-then-user-reconnects gets a run', !isStuck, _exit(answer));
  }

  /// What the app tells its own downloads, the subscription's among them.
  String get _ownRoute {
    try {
      return FlClashHttpOverrides.findProxyFor(_app, Uri.parse(_feed.url));
    } catch (error) {
      return '$error';
    }
  }

  Future<void> _lostPick(String moment, Map<String, String> servers) async {
    await _settle();
    final picked = _pick;
    final trace = await _during(
      const Duration(seconds: 12),
      () => _update(_subscription(servers)),
      patience: const Duration(seconds: 20),
    );
    await _report(
      moment,
      trace,
      isReproduced: trace.exits.lastOrNull != 'via-B' && trace.banners.isEmpty,
      extra: 'saved-pick=$picked -> $_pick',
    );
    final restored = await _during(
      const Duration(seconds: 8),
      () => _update(_subscription(_servers)),
      patience: const Duration(seconds: 20),
    );
    await _report(
      '$moment-then-restored',
      restored,
      isReproduced: restored.exits.lastOrNull != 'via-B',
      extra: 'saved-pick=$_pick',
    );
  }

  Future<void> _smallChange(String moment) async {
    await _settle();
    final download = await _Download.open();
    try {
      final same = await _during(const Duration(seconds: 6), () {
        download.mark();
        return _update(_subscription(_servers));
      });
      await _report(
        '3-same-subscription-again',
        same,
        isReproduced: !download.flows,
        extra: '$download',
      );
      final changed = await _during(const Duration(seconds: 12), () {
        download.mark();
        return _update(_subscription(const {..._servers, 'D': 'D'}));
      }, patience: const Duration(seconds: 20));
      await _report(
        moment,
        changed,
        isReproduced: !download.flows,
        extra: '$download',
      );
    } finally {
      download.close();
    }
  }

  Future<void> _coreKilled(String moment) async {
    await _settle();
    final killed = await _during(
      const Duration(seconds: 45),
      () => _kill('concord'),
    );
    final alive = await _coreMemory() > 0;
    final guard = await _quietly(_core.getGuardStatus);
    await _report(
      moment,
      killed,
      isReproduced: killed.isOpen,
      extra:
          'core-process=${alive ? 'running' : 'gone'} '
          'core-status=${_app.read(coreStatusProvider).name} '
          'stop-reason=${_app.read(coreStopReasonProvider)} '
          'helper-guard=${guard?.state.name} '
          'window=${WidgetsBinding.instance.lifecycleState?.name}',
    );
    if (!killed.isOpen) return;
    final pressed = await _during(
      const Duration(seconds: 6),
      () async => _app.read(commonActionProvider.notifier).toggleRunning(),
      patience: _patience,
    );
    await _report(
      '4-then-user-connects',
      pressed,
      isReproduced: pressed.isOpen,
      extra: 'back-after=${pressed.back}',
    );
  }
}

/// The subscription a provider serves.
final class _Feed {
  _Feed._(this._server);

  static Future<_Feed> open() async {
    final feed = _Feed._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    feed._server.listen((request) {
      feed.served++;
      request.response.write(feed.yaml);
      unawaited(request.response.close());
    });
    return feed;
  }

  final HttpServer _server;
  String yaml = '';
  int served = 0;

  String get url => 'http://127.0.0.1:${_server.port}/';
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
    _answers.add((at: _clock.elapsed, exit: answer));
  }

  void stop() {
    _timer.cancel();
    _stopped = _clock.elapsed;
  }

  Duration get silence =>
      (_stopped ?? _clock.elapsed) - (_answers.lastOrNull?.at ?? _started);

  bool get isOpen => silence > const Duration(seconds: 2);

  Duration get cut {
    if (isOpen) return silence;
    var from = _started;
    var longest = Duration.zero;
    for (final (:at, exit: _) in _answers) {
      if (at - from > longest) longest = at - from;
      from = at;
    }
    return longest;
  }

  Duration? answeredAfter(Duration moment) {
    for (final (:at, exit: _) in _answers) {
      if (at > moment) return at - moment;
    }
    return null;
  }

  List<String> get exits {
    final exits = <String>[];
    for (final (at: _, :exit) in _answers) {
      final shown = _exit(exit);
      if (exits.lastOrNull != shown) exits.add(shown);
    }
    return exits;
  }
}

/// A download another program keeps open, as a call or a film does.
final class _Download {
  _Download._(this._curl);

  static Future<_Download> open() async {
    final curl = await Process.start(Platform.isWindows ? 'curl.exe' : 'curl', [
      ...['--silent', '--no-buffer', '--max-time', '100', '--noproxy', '*'],
      'http://$_target/stream',
    ]);
    final download = _Download._(curl);
    curl.stdout.listen((chunk) {
      download
        .._bytes += chunk.length
        .._last = _clock.elapsed;
    });
    unawaited(curl.stderr.drain<void>());
    unawaited(
      curl.exitCode.then((code) {
        download
          .._code = code
          .._ended = _clock.elapsed;
      }),
    );
    for (var i = 0; i < 50 && download._bytes < 10240; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!download.flows) throw StateError('no long connection: $download');
    return download;
  }

  final Process _curl;
  var _bytes = 0;
  var _last = Duration.zero;
  var _marked = Duration.zero;
  int? _code;
  Duration? _ended;

  void mark() => _marked = _clock.elapsed;

  bool get flows =>
      _code == null && _clock.elapsed - _last < const Duration(seconds: 1);

  void close() => _curl.kill();

  @override
  String toString() {
    if (flows) return 'long-connection=alive ($_bytes bytes)';
    final data = (_last - _marked).inMilliseconds;
    return 'long-connection=broken, last data $data ms after the update, '
        '${_ended == null ? 'still hanging' : 'curl exited with $_code '
                  '${(_ended! - _marked).inMilliseconds} ms after it'} '
        '($_bytes bytes)';
  }
}

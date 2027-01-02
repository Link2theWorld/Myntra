import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:async/async.dart';
import 'package:collection/collection.dart';
import 'package:fl_clash/common/legacy_rules.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/common/task.dart';
import 'package:fl_clash/common/yaml.dart';
import 'package:fl_clash/core/concord/inner_groups.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:fl_clash/core/concord/provider_compat.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/concord.dart';
import 'package:fl_clash/core/desktop/concord_check.dart';
import 'package:fl_clash/core/desktop/concord_links.dart';
import 'package:fl_clash/core/desktop/concord_network.dart';
import 'package:fl_clash/core/desktop/concord_service.dart';
import 'package:fl_clash/core/desktop/concord_session_rpc.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/event.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/views/connection/concord_connection.dart';
import 'package:fl_clash/views/connection/concord_session_links.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod/riverpod.dart';

import '../test/core/desktop/fake_concord_helper.dart';
import '../test/helpers/legacy_rules.dart';
import '../test/helpers/test_profiles.dart';
import '../test/plugins/code_forge/support.dart' show initEditorNative;
import 'e2e/stand_in_node.dart';

/// A node [_endpoint] can stand in for.
String _node(String name, int port, {bool udp = false}) =>
    '{name: "$name", type: vless, server: 127.0.0.1, port: $port, '
    'uuid: $standInUuid, udp: $udp}';

void main() {
  if (const String.fromEnvironment('CONCORD_CORE').isEmpty) {
    throw StateError('Run make concord-test');
  }
  late Directory appHome;
  setUpAll(() async {
    // The app and its Core talk through the Rust library.
    await initEditorNative();
    appHome = await Directory.systemTemp.createTemp('concord-shell-');
    AppPath.configureConcord(appHome);
  });
  tearDownAll(() => appHome.delete(recursive: true));
  test(
    'switches A → B, fails closed, recovers only on explicit selection',
    _selection,
  );
  test('local HTTP goes through Concord and fails closed after exit', () async {
    const core = ConcordDesktop(String.fromEnvironment('CONCORD_CORE'));
    expect(await const ConcordCheck(core).run(), isPositive);
  });
  test('UDP does not go direct where the node takes none', _rejectUdp);
  test('global mode only leaves through the server picked', _globalMode);
  test('a site leaves where its rule says, in any mode', _siteRules);
  test('the exit address is asked through the server picked', _exitAddress);
  test('the locked TUN applies without a warning', _lockedTun);
  test('a server that left its list is refused, and said so', _leftServer);
  test('a rule list is not fetched around the server', _listDownload);
  for (final guarded in [false, true]) {
    test(
      'a rule list is not fetched for want of the server it names, '
      '${guarded ? 'guarded' : 'unguarded'}',
      () => _namedListDownload(guarded: guarded),
    );
  }
  test('only the first server list comes directly', _firstLists);
  test('a guarded run fetches no server list directly', _guardedLists);
  for (final guarded in [false, true]) {
    final run = guarded ? 'guarded' : 'open';
    test('sites keep to their rules beside a profile of lists, $run', () {
      return _sitesOfLists(guarded: guarded);
    });
    test('sites keep to their rules beside what the Core lacks, $run', () {
      return _sitesBesideGaps(guarded: guarded);
    });
  }
  for (final guarded in [true, false]) {
    final run = guarded ? 'guarded' : 'bare';
    test('the rules of an older version are taken, $run', () {
      return _olderRules(guarded: guarded);
    });
  }
  test('a listener leaves by what it names, or not at all', _listenerExits);
  test('a node that hides its name never says it', _hiddenNames);
  test(
    'names go to no other server for want of the one named',
    _lostNameServer,
  );
  test('a node goes by the one before it, or not at all', _chained);
  test('a subscription of links keeps every node, or says so', _linkList);
  test('a rule the Core does not know refuses, and is said', _unknownRules);
  test('a port is for this machine and asks for its login', _localPorts);
  test('shared Concord controller decodes a node share link', () async {
    final home = await Directory.systemTemp.createTemp('concord-links-');
    addTearDown(() => home.delete(recursive: true));
    final backend = ConcordService(
      const String.fromEnvironment('CONCORD_CORE'),
    );
    addTearDown(backend.close);
    await backend.start();
    await backend.initialize(home.path);
    final decoded = await backend.decodeShareLinks([
      'vless://$standInUuid@127.0.0.1:1080#Local',
    ]);
    expect(decoded.single.single, containsPair('type', 'vless'));
    expect(decoded.single.single, containsPair('name', 'Local'));
  });
  test('the shell can apply its working config without a profile', () async {
    final home = await Directory.systemTemp.createTemp('concord-shell-');
    addTearDown(() => home.delete(recursive: true));
    final backend = ConcordService(
      const String.fromEnvironment('CONCORD_CORE'),
    );
    addTearDown(backend.close);
    await backend.start();
    await backend.initialize(home.path);
    final port = await reserveLoopbackPort();
    await File(p.join(home.path, 'config.yaml')).writeAsString('''
mixed-port: $port
allow-lan: false
rules:
  - MATCH,REJECT
''');
    await backend.setupConfig(
      const SetupParams(
        selectedMap: {},
        options: CoreOptions(testUrl: 'http://127.0.0.1/'),
      ),
    );
    await backend.startListener();
    expect(backend.readyMixedPort, port);
    await backend.stop();
    expect(backend.readyMixedPort, isNull);
  });
  test(
    'Concord lifecycle negotiates, applies, patches and rejects invalid profiles',
    () async {
      final home = await Directory.systemTemp.createTemp('concord-backend-');
      addTearDown(() => home.delete(recursive: true));
      final backend = ConcordService(
        const String.fromEnvironment('CONCORD_CORE'),
      );
      addTearDown(backend.close);
      final first = await backend.start();
      expect(await backend.isInit, isFalse);
      await backend.initialize(home.path);
      expect(await backend.isInit, isTrue);
      expect(backend.readyMixedPort, isNull);
      expect(backend.capabilities!.methods, contains('config.patch'));
      await expectLater(
        backend.startListener(),
        throwsA(isA<CoreMethodException>()),
      );
      final base = await File(
        p.join(home.path, 'profile.yaml'),
      ).writeAsString('rules:\n  - MATCH,REJECT\n');
      const options = CoreOptions(testUrl: 'http://127.0.0.1/');
      await backend.setupConfig(
        SetupParams(
          base: SetupBase(path: base.path, overlay: 'log-level: warning'),
          selectedMap: const {},
          options: options,
        ),
      );
      expect(
        (await backend.engineStates().first).phase,
        ConcordEnginePhase.configured,
      );
      final port = await reserveLoopbackPort();
      await backend.updateConfig(
        const UpdateParams(
          tun: Tun(enable: false),
          mixedPort: 0,
          allowLan: false,
          mode: Mode.rule,
          logLevel: LogLevel.warning,
          options: options,
        ).copyWith(mixedPort: port),
      );
      expect((await backend.call('config.general'))['mixedPort'], port);
      await backend.startListener();
      expect((await backend.engineStates().first).isReady, isTrue);
      expect(backend.readyMixedPort, port);
      await backend.stopListener();
      expect(backend.readyMixedPort, isNull);
      await backend.startListener();
      expect(backend.readyMixedPort, port);
      await base.writeAsString('rules: [');
      await expectLater(
        backend.apply(base.path),
        throwsA(
          isA<ConcordRpcError>().having(
            (error) => error.code,
            'kind',
            'rejected',
          ),
        ),
      );
      expect((await backend.engineStates().first).isReady, isTrue);
      expect(backend.readyMixedPort, port);
      (await Socket.connect(InternetAddress.loopbackIPv4, port)).destroy();
      final restarted = await backend.restart();
      expect(
        restarted.session!.connectionGeneration,
        greaterThan(first.session!.connectionGeneration),
      );
      expect(await backend.isInit, isFalse);
      expect(backend.capabilities, isNull);
    },
  );

  test(
    'saved YAML builds and runs with providers, rules and a saved pick',
    () async {
      final home = await Directory.systemTemp.createTemp('concord-profile-');
      addTearDown(() => home.delete(recursive: true));
      final backend = ConcordService(
        const String.fromEnvironment('CONCORD_CORE'),
      );
      addTearDown(backend.close);
      await backend.start();
      await backend.initialize(home.path);
      final port = await reserveLoopbackPort();
      final path = p.join(home.path, 'saved.yaml');
      await File(path).writeAsString('''
proxies:
  - ${_node('inline', 1)}
proxy-groups:
  - {name: Pick, type: select, proxies: [inline, REJECT], use: [local]}
proxy-providers:
  local:
    type: inline
    payload:
      - ${_node('provider-node', 2)}
rule-providers:
  local:
    type: inline
    behavior: domain
    payload: [example.test]
sub-rules:
  local: ['MATCH,Pick']
rules:
  - RULE-SET,local,Pick
  - MATCH,REJECT
''');
      final inspected = await backend.getProfileBase(path);
      expect(inspected.proxyGroups, 1);
      expect(inspected.matchRules, ['MATCH,REJECT']);
      final listeners = await reserveLoopbackPort();
      final overlay = await File(path).readAsString();
      final params = SetupParams(
        base: SetupBase(
          path: path,
          overlay:
              '''
mixed-port: $port
allow-lan: false
tun: {enable: false}
listeners:
  - {name: local, type: http, listen: 127.0.0.1, port: $listeners}
${overlay.substring(overlay.indexOf('proxy-providers:'), overlay.indexOf('sub-rules:'))}
''',
        ),
        selectedMap: {'Pick': 'REJECT'},
        options: const CoreOptions(testUrl: 'http://127.0.0.1/'),
      );
      await backend.setupConfig(params);
      await backend.startListener();
      expect(backend.readyMixedPort, port);
      expect(await backend.profileSelections(path), {'Pick': 'REJECT'});
      final groups = await backend.getProxies();
      expect(groups.proxies['Pick'], containsPair('now', 'REJECT'));
      expect(
        groups.proxies['provider-node'],
        containsPair('provider-name', 'local'),
      );
      final extra = await Socket.connect(
        InternetAddress.loopbackIPv4,
        listeners,
      );
      extra.destroy();
      final watch = StreamIterator(backend.proxyChanges());
      addTearDown(watch.cancel);
      expect(await watch.moveNext(), isTrue);
      final changed = await backend.selectProfileProxy(
        path,
        const ChangeProxyParams(groupName: 'Pick', proxyName: 'inline'),
      );
      expect(changed.changed, isTrue);
      expect(
        await watch.moveNext().timeout(const Duration(seconds: 3)),
        isTrue,
      );
      expect(await backend.profileSelections(path), {'Pick': 'inline'});
      final working = await File(
        p.join(home.path, 'config.yaml'),
      ).readAsString();
      expect(working, contains('sub-rules:'));
      expect(working, contains('rule-providers:'));
      final other = p.join(home.path, 'other.yaml');
      await File(other).writeAsString('''
proxies:
  - ${_node('spare', 3)}
proxy-groups:
  - {name: Pick, type: select, proxies: [DIRECT, REJECT]}
rules: ['MATCH,Pick']
''');
      await backend.setupConfig(
        params.copyWith(
          base: SetupBase(path: other, overlay: 'mixed-port: $port'),
          selectedMap: {'Pick': 'DIRECT'},
        ),
      );
      expect(await backend.profileSelections(other), {'Pick': 'DIRECT'});
      expect(await backend.profileSelections(path), isNull);
      await backend.setupConfig(
        params.copyWith(selectedMap: {'Pick': 'inline'}),
      );
      expect(await backend.profileSelections(path), {'Pick': 'inline'});

      // The Core goes on as it was where it cannot open what it is to change to.
      final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(taken.close);
      final running = File(p.join(home.path, 'config.yaml'));
      final before = await running.readAsString();
      Object? refusal;
      try {
        await backend.setupConfig(
          params.copyWith(
            base: SetupBase(
              path: path,
              overlay: params.base!.overlay.replaceFirst(
                'mixed-port: $port',
                'mixed-port: ${taken.port}',
              ),
            ),
            selectedMap: {'Pick': 'inline'},
          ),
        );
      } catch (error) {
        refusal = error;
      }
      expect(refusal, isA<ConcordRpcError>());
      expect(
        concordServiceFaults(refusal).single,
        isA<ConcordServiceFault>()
            .having(
              (fault) => fault.address,
              'address',
              contains(':${taken.port}'),
            )
            .having((fault) => fault.reason, 'reason', 'address_in_use'),
      );
      expect((await backend.engineStates().first).isReady, isTrue);
      expect(backend.readyMixedPort, port);
      expect(await running.readAsString(), before);
      expect(await backend.profileSelections(path), {'Pick': 'inline'});

      await File(path).writeAsString('''
proxies:
  - {name: unsupported, type: unimplemented-protocol}
rules: ['MATCH,unsupported']
''');
      await backend.setupConfig(params);
      expect(backend.shortfalls.skippedNodes, ['unsupported']);
      expect(backend.readyMixedPort, port);
      await File(path).writeAsString('rules: ["DOMAIN,example.test"]');
      await expectLater(
        backend.setupConfig(params),
        throwsA(isA<CoreMethodException>()),
      );
      expect(backend.readyMixedPort, port);
      expect(await backend.profileSelections(path), {'Pick': 'REJECT'});
      await backend.stopListener();
      await expectLater(
        backend.setupConfig(params),
        throwsA(isA<CoreMethodException>()),
      );
      expect(backend.readyMixedPort, isNull);
      await expectLater(
        backend.startListener(),
        throwsA(isA<CoreMethodException>()),
      );
    },
  );
  test('Concord reports a blocked listener as a fault, not readiness', () async {
    final home = await Directory.systemTemp.createTemp('concord-fault-');
    addTearDown(() => home.delete(recursive: true));
    final occupied = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(occupied.close);
    final backend = ConcordService(
      const String.fromEnvironment('CONCORD_CORE'),
    );
    addTearDown(backend.close);
    await backend.start();
    await backend.initialize(home.path);
    await File(p.join(home.path, 'config.yaml')).writeAsString(
      "mixed-port: ${occupied.port}\nbind-address: 127.0.0.1\nrules: ['MATCH,REJECT']\n",
    );
    await backend.apply();
    await expectLater(
      backend.startEngine(),
      throwsA(
        isA<CoreMethodException>().having(
          (error) => error.details,
          'status',
          isA<ConcordEngineStatus>().having(
            (status) => status.faults,
            'faults',
            isNotEmpty,
          ),
        ),
      ),
    );
    expect((await backend.engineStates().first).isReady, isFalse);
  });
  test(
    'a missing Concord executable does not launch another backend',
    () async {
      final home = await Directory.systemTemp.createTemp('concord-missing-');
      addTearDown(() => home.delete(recursive: true));
      final missing = CoreController.concord(p.join(home.path, 'missing'));
      final container = ProviderContainer(
        overrides: [coreHandlerProvider.overrideWithValue(missing)],
      );
      addTearDown(container.dispose);
      final controller = container.read(coreHandlerProvider);
      addTearDown(controller.close);
      await expectLater(
        controller.start(),
        throwsA(
          isA<DesktopCoreFailure>().having(
            (failure) => failure.cause,
            'launch failure',
            isA<ProcessException>(),
          ),
        ),
      );
      expect(await controller.isInit, isFalse);
    },
  );
  test('preserves colons in passwords, encoded either way', () async {
    const core = ConcordDesktop(String.fromEnvironment('CONCORD_CORE'));
    const method = 'aes-128-gcm';
    final links = await core.decodeShareLinks([
      'ss://$method:example%3Aonly@127.0.0.1:1080#Plain',
      'ss://${base64Url.encode(utf8.encode('$method:example:only')).replaceAll('=', '')}@127.0.0.1:1080#Encoded',
    ]);
    for (final link in links) {
      expect(link.single['password'], 'example:only');
      expect(link.single['cipher'], method);
    }
    final proxies = await core.decodeShareLinks([
      'socks5://fixture:example%3Aonly@127.0.0.1:1080#Plain',
      'socks://${base64.encode(utf8.encode('fixture:example:only')).replaceAll('=', '')}@127.0.0.1:1080#Encoded',
      'https://fixture:example%3Aonly@127.0.0.1:8443#Secured',
    ]);
    for (final proxy in proxies) {
      expect(proxy.single['username'], 'fixture');
      expect(proxy.single['password'], 'example:only');
    }
    final nodes = [for (final link in proxies) link.single];
    await core.validateProxies(nodes);
  });
  test('applies editor data through Concord', () async {
    final core = CoreController.concord(
      const String.fromEnvironment('CONCORD_CORE'),
    );
    addTearDown(core.close);
    await core.start();
    await core.init(0);
    final scope = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(core),
        profilesProvider.overrideWith(TestProfiles.new),
      ],
    );
    addTearDown(scope.dispose);

    const node = {
      'name': 'Editor node',
      'type': 'vless',
      'server': '127.0.0.1',
      'port': 1080,
      'uuid': standInUuid,
    };
    final dialer = {...node, 'name': 'Relay hop', 'port': 1081};
    expect(await core.validateProxies([node, dialer]), isEmpty);
    final issues = await core.validateProxies([
      node,
      {'name': 'Unsupported', 'type': 'sudoku'},
      {'name': 'Unsupported', 'type': 'trusttunnel'},
    ]);
    expect(issues.keys, [1, 2]);
    expect(issues.values, everyElement(isNotEmpty));

    const provider = ClashProvider(
      id: 44,
      label: 'app-rules',
      behavior: RuleProviderBehavior.domain,
      format: RuleProviderFormat.yaml,
    );
    final source = File(await provider.path);
    await source.create(recursive: true);
    await source.writeAsString('payload: [smoke.example]\n');
    final prepared = provider.withInfo(
      await core.compileRuleSet(provider.fileName),
    );
    expect(prepared.isCompiled, isTrue);
    expect(await File(await prepared.corePath).length(), isPositive);

    final setup = scope.read(setupActionProvider.notifier);
    const state = SetupState(
      profileId: null,
      profileLastUpdateDate: null,
      profileType: ProfileType.file,
      rules: [],
      proxyGroups: [],
      overrides: ProfileOverrides(),
    );
    const options = CoreOptions(testUrl: 'https://example.test/204');
    final custom = await setup.getProfile(
      setupState: state.copyWith(
        profileId: 42,
        profileType: ProfileType.custom,
        proxyGroups: const [
          ProxyGroup(
            id: 1,
            name: 'Editor group',
            type: GroupType.Selector,
            proxies: ['Editor node', 'Relay hop'],
          ),
        ],
        appProxies: [
          const CustomProxy(id: 1, definition: node),
          CustomProxy(id: 2, definition: dialer),
        ],
        proxyDialers: const {1: 'Relay hop'},
        clashProviders: [prepared],
        rules: [
          Rule.parse('RULE-SET,app-rules,Editor group', id: 1),
          Rule.parse('MATCH,REJECT', id: 2),
        ],
      ),
      patchConfig: const PatchClashConfig(mode: Mode.rule),
    );
    final customYaml = await core.buildProfile(custom.base!);
    expect(customYaml, contains('dialer-proxy: "Relay hop"'));
    expect(await File(custom.base!.path).exists(), isFalse);
    await core.setupConfig(
      params: SetupParams(
        base: custom.base,
        selectedMap: const {'Editor group': 'Relay hop'},
        options: options,
      ),
    );
    expect(await core.concordProfileSelections(42), {
      'Editor group': 'Relay hop',
    });
    expect(
      (await core.getExternalProviders()).map((entry) => entry.name),
      contains('app-rules'),
    );
  });

  test('the app reads memory, rules and routes of a live Core', _telemetry);
  test(
    'the shared service reports traffic, connections, rules and logs',
    () async {
      final home = await Directory.systemTemp.createTemp('concord-telemetry-');
      addTearDown(() => home.delete(recursive: true));
      final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => origin.close(force: true));
      final release = Completer<void>();
      origin.listen((request) async {
        request.response
          ..bufferOutput = false
          ..write('x' * 200000);
        await release.future;
        await request.response.close();
      });
      final events = _Events();
      coreEventManager.addListener(events);
      addTearDown(() => coreEventManager.removeListener(events));
      final backend = ConcordService(
        const String.fromEnvironment('CONCORD_CORE'),
      );
      addTearDown(backend.close);
      await backend.start();
      await backend.initialize(home.path);
      final port = await reserveLoopbackPort();
      await File(p.join(home.path, 'config.yaml')).writeAsString('''
mixed-port: $port
log-level: debug
rules:
  - IP-CIDR,127.0.0.0/8,DIRECT
  - MATCH,REJECT
''');
      await backend.setupConfig(
        const SetupParams(
          selectedMap: {},
          options: CoreOptions(testUrl: 'http://127.0.0.1/'),
        ),
      );
      await backend.startLog();
      await backend.startListener();
      await backend.getNodeTraffic();
      expect((await backend.watchRoute(true)).running, isTrue);
      expect((await backend.getRules()).length, 2);
      expect((await backend.getMemoryStats()).rss, greaterThan(0));

      final client = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:$port';
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(
        Uri.parse('http://127.0.0.1:${origin.port}/'),
      );
      final response = await request.close();
      var received = 0;
      final done = response
          .listen((chunk) => received += chunk.length)
          .asFuture();
      await _until(() async => await backend.getConnectionCount() == 1);
      await _until(
        () async => (await backend.getTotalTraffic()).down >= 200000,
      );
      final open = await backend.getConnectionsWith((items) => items.single);
      expect(open.metadata.destinationPort, '${origin.port}');
      expect(open.rule, 'IPCIDR');
      release.complete();
      await done;
      expect(received, 200000);
      await _until(() async => await backend.getConnectionCount() == 0);
      // Mynthe 0.1.1 counts a node's traffic once its connection has closed.
      await _until(
        () async =>
            ((await backend.getNodeTraffic())['DIRECT']?.download ?? 0) >=
            200000,
      );
      await _until(() async => events.closed.contains(open.id));
      expect(events.requests.map((info) => info.id), contains(open.id));
      // Mynthe 0.1.1 logs what fails, and no connection that works.
      final blocked = await client.getUrl(Uri.parse('http://blocked.test/'));
      expect((await blocked.close()).statusCode, HttpStatus.forbidden);
      await _until(() async => events.logs.isNotEmpty);

      await backend.resetTraffic();
      expect((await backend.getTotalTraffic()).down, 0);
      await backend.reportNetworkChange();
      await backend.stopListener();
      await _until(() async => events.routes.any((route) => !route.running));
      await backend.watchRoute(false);
      await backend.stopLog();
      await backend.restart();
      await expectLater(
        backend.getTraffic(),
        throwsA(isA<CoreMethodException>()),
      );
      await backend.initialize(home.path);
      expect(await backend.getConnectionCount(), 0);
    },
  );

  test('desktop service validates with real Concord and no Go RPC', () async {
    const service = ConcordDesktop(String.fromEnvironment('CONCORD_CORE'));
    final home = await Directory.systemTemp.createTemp('profile-');
    addTearDown(() => home.delete(recursive: true));
    final profile = File('${home.path}/test.yaml');
    const valid = 'rules:\n  - MATCH,DIRECT\n';
    await profile.writeAsString(valid);
    expect(await service.validate(profile.path), isNull);
    expect(await profile.readAsString(), valid);
    const broken = 'rules: [';
    await profile.writeAsString(broken);
    expect(await service.validate(profile.path), isNotEmpty);
    expect(await profile.readAsString(), broken);
  });
  test(
    'shared profile validation converts raw subscriptions with Concord',
    () async {
      final core = CoreController.concord(
        const String.fromEnvironment('CONCORD_CORE'),
      );
      addTearDown(core.close);
      await core.start();
      await core.init(0);
      final file = File(p.join(appHome.path, 'subscription.yaml'));
      const original = 'ss://YWVzLTEyOC1nY206cGFzcw@127.0.0.1:1080#Myntra';
      Future<Map<String, Object?>> convert(String links) async {
        await file.writeAsString(base64.encode(utf8.encode(links)));
        expect(await core.validateProfile(file.path), isNull);
        return loadPlainYaml(await file.readAsString()) as Map<String, Object?>;
      }

      final saved = await convert(original);
      final savedNode = (saved['proxies'] as List).single as Map;
      final savedPick = savedNode['name'] as String;
      expect(savedPick, isNot('Myntra'));
      expect(saved['rules'], ['MATCH,Myntra']);

      final refreshed = await convert(
        'ss://YWVzLTEyOC1nY206cGFzcw@127.0.0.1:1081#'
        '${Uri.encodeComponent(savedPick)}\n$original',
      );
      final nodes = (refreshed['proxies'] as List).cast<Map>();
      expect(
        nodes.singleWhere((node) => node['name'] == savedPick)['port'],
        savedNode['port'],
      );
      expect(nodes.map((node) => node['name']).toSet(), hasLength(2));
      expect(refreshed['proxy-groups'], [
        {
          'name': 'Myntra',
          'type': 'select',
          'proxies': nodes.map((node) => node['name']).toList(),
        },
      ]);
      const brokenYaml = '''
proxies: []
rules: ['DOMAIN,example.test']
''';
      await file.writeAsString(brokenYaml);
      expect(await core.validateProfile(file.path), isNotNull);
      expect(await file.readAsString(), brokenYaml);
    },
  );
  test('imports profiles for one session without writing app data', () async {
    final home = await Directory.systemTemp.createTemp('profiles-');
    addTearDown(() => home.delete(recursive: true));
    final release = File(p.join(home.path, 'Myntra', 'share-links.yaml'));
    await release.create(recursive: true);
    await release.writeAsString('release data');
    final developer = Directory(
      p.join(home.path, 'io.github.link2theworld.myntra.concord.developer'),
    );
    const core = ConcordDesktop(String.fromEnvironment('CONCORD_CORE'));
    final links = ConcordSessionLinks(core);
    final imported = File(p.join(home.path, 'selected.yaml'));
    final yaml =
        '''
proxies:
  - ${_node('File', 1080)}
''';
    await imported.writeAsString(yaml);
    final snapshot = await ConcordFile.read(imported.path);
    final moved = await imported.rename(p.join(home.path, 'moved.yaml'));
    final replacement = yaml.replaceFirst('File', 'Replacement');
    await imported.writeAsString(replacement);
    final fileProfile = await core.loadContent(snapshot.content);
    expect(fileProfile.nodes, ['File']);
    await fileProfile.close();
    String link(Object port, String name, [String query = '']) =>
        'vless://$standInUuid@127.0.0.1:$port$query#$name';
    expect(await links.addLinks(link(1080, 'Local')), 'Local');
    await expectLater(
      links.addLinks(link(65536, 'Invalid')),
      throwsFormatException,
    );
    await expectLater(links.addLinks('vless://broken'), throwsFormatException);
    await links.addLinks(link(1081, 'Local'));
    const tls = '?security=tls&sni=node.test';
    await links.addLinks('${link(8080, 'Plain')}\n${link(8443, 'TLS', tls)}');
    final secured = (await core.decodeShareLinks([
      link(8443, 'TLS', tls),
    ])).single.single;
    expect(secured['tls'], isTrue);
    expect(secured['skip-cert-verify'], isNot(isTrue));
    final profile = await links.connect();
    addTearDown(profile.close);
    expect(profile.nodes, ['Local', 'Local-01', 'Plain', 'TLS']);
    expect(profile.selected, 'Local');
    await expectLater(
      ConcordSessionLinks(core).connect(),
      throwsFormatException,
    );
    expect(await developer.exists(), isFalse);
    expect(await release.readAsString(), 'release data');
    expect(await moved.readAsString(), yaml);
    expect(await imported.readAsString(), replacement);
  });
}

Future<void> _until(Future<bool> Function() ready) async {
  final trace = StackTrace.current;
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!await ready()) {
    if (DateTime.now().isAfter(deadline)) {
      Error.throwWithStackTrace(TestFailure('Concord never got there'), trace);
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

class _Events with CoreEventListener {
  final requests = <TrackerInfo>[];
  final closed = <String>{};
  final logs = <Log>[];
  final routes = <RouteSnapshot>[];

  @override
  void onRequest(TrackerInfo trackerInfo) => requests.add(trackerInfo);

  @override
  void onRequestsClosed(Set<String> ids) => closed.addAll(ids);

  @override
  void onLog(Log log) => logs.add(log);

  @override
  void onRouteChanged(RouteSnapshot snapshot) => routes.add(snapshot);
}

Future<void> _rejectUdp() async {
  final loopback = InternetAddress.loopbackIPv4;
  final target = await RawDatagramSocket.bind(loopback, 0);
  addTearDown(target.close);
  final received = Completer<Datagram>();
  final listener = target.listen((event) {
    if (event != RawSocketEvent.read) return;
    final packet = target.receive();
    if (packet != null && !received.isCompleted) received.complete(packet);
  });
  addTearDown(listener.cancel);

  final outbound = await ServerSocket.bind(loopback, 0);
  addTearDown(outbound.close);
  const core = ConcordDesktop(String.fromEnvironment('CONCORD_CORE'));
  final profile = await core.loadContent('''
proxies:
  - ${_node('TCP only', outbound.port)}
''');
  addTearDown(profile.close);
  expect(profile.selected, 'TCP only');

  const timeout = Duration(seconds: 5);
  final control = await Socket.connect(
    loopback,
    profile.port,
    timeout: timeout,
  );
  addTearDown(control.destroy);
  final replies = ChunkedStreamReader<int>(control);
  addTearDown(replies.cancel);
  control.add([5, 1, 0]);
  expect(await replies.readChunk(2).timeout(timeout), [5, 0]);

  final client = await RawDatagramSocket.bind(loopback, 0);
  addTearDown(client.close);
  control.add([
    5,
    3,
    0,
    1,
    ...loopback.rawAddress,
    client.port >> 8,
    client.port & 0xff,
  ]);
  final relay = await replies.readChunk(10).timeout(timeout);
  expect(relay.take(8), [5, 0, 0, 1, ...loopback.rawAddress]);
  final relayPort = (relay[8] << 8) | relay[9];
  final packet = [
    0,
    0,
    0,
    1,
    ...loopback.rawAddress,
    target.port >> 8,
    target.port & 0xff,
    ...utf8.encode('Concord UDP fixture'),
  ];
  expect(client.send(packet, loopback, relayPort), packet.length);
  await expectLater(
    received.future.timeout(const Duration(seconds: 1)),
    throwsA(isA<TimeoutException>()),
    reason: 'The loopback destination must not receive a direct UDP packet.',
  );
}

Future<HttpServer> _origin(List<String> hits) async {
  final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => target.close(force: true));
  target.listen((request) async {
    hits.add('direct');
    request.response.write('direct');
    await request.response.close();
  });
  return target;
}

/// A server that answers every request to port [target] with its own name.
Future<ServerSocket> _endpoint(
  String name,
  List<String> hits,
  int target, {
  StandInKind kind = StandInKind.vless,
}) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(server.close);
  server.listen((socket) async {
    hits.add(name);
    final reader = ChunkedStreamReader<int>(socket);
    try {
      expect((await kind.accept(reader, socket)).port, target);
      await readHttpHead(reader);
      socket.write(
        'HTTP/1.1 200 OK\r\nContent-Length: ${name.length}\r\n'
        'Connection: close\r\n\r\n$name',
      );
      await socket.flush();
      await socket.close();
    } on SocketException {
      socket.destroy();
    } finally {
      await reader.cancel();
    }
  });
  return server;
}

/// A plain VLESS server that passes on what it gets.
Future<ServerSocket> _hop(String name, List<String> hits) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(server.close);
  server.listen((socket) async {
    hits.add(name);
    final reader = ChunkedStreamReader<int>(socket);
    try {
      await passOn(
        reader,
        socket,
        await StandInKind.vless.accept(reader, socket),
      );
    } on SocketException {
      // The other end hung up.
    } finally {
      socket.destroy();
      await reader.cancel();
    }
  });
  return server;
}

/// Global mode must not fall back to what a profile, or Concord's own GLOBAL
/// group, sends direct.
Future<void> _globalMode() async {
  final home = await Directory.systemTemp.createTemp('concord-global-');
  addTearDown(() => home.delete(recursive: true));
  final hits = <String>[];
  final target = await _origin(hits);
  final a = await _endpoint('A', hits, target.port);
  final b = await _endpoint('B', hits, target.port);
  final path = p.join(home.path, 'saved.yaml');
  await File(path).writeAsString('''
proxies:
  - ${_node('A', a.port)}
  - ${_node('B', b.port)}
proxy-groups:
  - {name: Pick, type: select, proxies: [DIRECT, A]}
rules: ['DOMAIN,localhost,Pick', 'MATCH,Pick']
''');
  final backend = ConcordService(
    const String.fromEnvironment('CONCORD_CORE'),
    geodataPath: 'core/geodata',
  );
  addTearDown(backend.close);
  await backend.start();
  await backend.initialize(home.path);
  final port = await reserveLoopbackPort();
  SetupParams params(String mode) => SetupParams(
    base: SetupBase(path: path, overlay: 'mode: $mode\nmixed-port: $port'),
    selectedMap: const {'GLOBAL': 'DIRECT'},
    options: const CoreOptions(testUrl: 'http://127.0.0.1/'),
  );
  Future<String> request() async {
    final client = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:$port';
    try {
      final req = await client.get('localhost', target.port, '/');
      final response = await req.close().timeout(const Duration(seconds: 5));
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      return await utf8.decoder.bind(response).join();
    } finally {
      client.close(force: true);
    }
  }

  await backend.setupConfig(params('global'));
  await backend.startListener();
  expect(await request(), 'A');
  await backend.selectProfileProxy(
    path,
    const ChangeProxyParams(groupName: 'Myntra', proxyName: 'B'),
  );
  expect(await request(), 'B');
  expect(backend.udpCarrier, isNull);
  final groups = await backend.getProxies();
  expect(groups.all, isNot(contains('GLOBAL')));
  expect(groups.proxies.keys, isNot(contains('Myntra UDP')));
  await b.close();
  await expectLater(request(), throwsA(isA<HttpException>()));
  expect(hits, isNot(contains('direct')));
  expect(backend.matchTarget, 'REJECT');

  await backend.setupConfig(params('rule'));
  expect(backend.matchTarget, 'Pick');
  expect(await request(), 'direct');

  await File(path).writeAsString(
    jsonEncode(
      concordLinkProfile([
        {
          'name': 'A',
          'type': 'vless',
          'server': '127.0.0.1',
          'port': a.port,
          'uuid': standInUuid,
        },
      ]),
    ),
  );
  await backend.setupConfig(params('rule'));
  expect(await request(), 'A');
  final rules = (await backend.call('rule.list'))['rules'] as List;
  expect(rules.map((rule) => (rule as Map)['target']), [
    'REJECT',
    'Myntra UDP',
    'REJECT',
    'DIRECT',
    'DIRECT',
    'DIRECT',
    'Myntra UDP',
    'Myntra',
    'REJECT',
  ]);
}

Future<void> _siteRules() async {
  final home = await Directory.systemTemp.createTemp('concord-sites-');
  addTearDown(() => home.delete(recursive: true));
  final hits = <String>[];
  final a = await _endpoint('A', hits, 80);
  final b = await _endpoint('B', hits, 80);
  final path = p.join(home.path, 'saved.yaml');
  final document =
      '''
proxies:
  - ${_node('A', a.port)}
  - ${_node('US, LA [1]', b.port)}
proxy-groups:
  - {name: Pick, type: select, proxies: [A, DIRECT]}
  - {name: Abroad, type: select, proxies: [DIRECT, 'US, LA [1]']}
rules: ['DOMAIN-SUFFIX,example,DIRECT', 'MATCH,Pick']
''';
  await File(path).writeAsString(document);
  final backend = ConcordService(const String.fromEnvironment('CONCORD_CORE'));
  addTearDown(backend.close);
  await backend.start();
  await backend.initialize(home.path);
  final port = await reserveLoopbackPort();
  final outbounds = SiteOutbounds.fromJson(
    await backend.getProfileOutbounds(path),
    matchTarget: 'Pick',
  );
  SetupParams params(String mode, String target, {SiteLine? more}) {
    final plan = planSiteRules(
      SiteRules(
        rules: [
          SiteRule(
            id: 1,
            site: 'a.example',
            to: SiteRoute.server,
            target: SiteTarget(target),
          ),
          const SiteRule(id: 2, site: 'home.example', to: SiteRoute.home),
          const SiteRule(id: 3, site: 'ads.example', to: SiteRoute.block),
          const SiteRule(
            id: 4,
            site: 'www.home.example',
            exact: true,
            to: SiteRoute.direct,
          ),
        ],
      ),
      profileId: 1,
      outbounds: outbounds,
      isMobile: false,
    ).toJson();
    return SetupParams(
      base: SetupBase(
        path: path,
        overlay: 'mode: $mode\nmixed-port: $port',
        sites: {
          ...plan,
          'site': [
            if (more != null) {'head': more.head, 'end': more.end},
            ...plan['site']! as List,
          ],
        },
      ),
      selectedMap: const {},
      options: const CoreOptions(testUrl: 'http://127.0.0.1/'),
    );
  }

  Future<String> request(String host) => _askThrough(port, host, 80);

  Future<void> expectRules() async {
    expect(await request('a.example'), 'B');
    expect(await request('home.example'), 'A');
    expect(await request('ads.example'), 'refused');
  }

  for (final mode in ['rule', 'global']) {
    for (final target in ['US, LA [1]', 'Abroad']) {
      await backend.setupConfig(params(mode, target));
      await backend.startListener();
      await expectRules();
    }
  }
  final listed = await backend.getProxies();
  expect(listed.all, ['Myntra', 'Pick', 'Abroad']);

  const broken = (
    head: 'SUB-RULE,(NETWORK,TCP)',
    end: SiteEnd.refuse,
    tail: '',
    exposedOnly: false,
  );
  await expectLater(
    backend.checkSetup(params('rule', 'Abroad', more: broken)),
    throwsA(isA<CoreMethodException>()),
  );
  await backend.checkSetup(params('rule', 'Abroad'));
  expect(backend.running, isTrue);
  await expectRules();
  expect(await File(path).readAsString(), document);
}

Future<String> _askThrough(int port, String host, int to) async {
  final client = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:$port';
  try {
    final request = await client.get(host, to, '/');
    final response = await request.close().timeout(const Duration(seconds: 8));
    return response.statusCode == HttpStatus.ok
        ? await utf8.decoder.bind(response).join()
        : 'refused';
  } on HttpException {
    return 'refused';
  } on SocketException {
    return 'closed';
  } finally {
    client.close(force: true);
  }
}

Future<void> _exitAddress() async {
  final home = await Directory.systemTemp.createTemp('concord-exit-');
  addTearDown(() => home.delete(recursive: true));
  final hits = <String>[];
  final target = await _origin(hits);
  final node = await _endpoint('1.1.1.1', hits, target.port);
  final path = p.join(home.path, 'saved.yaml');
  await File(path).writeAsString('''
proxies:
  - ${_node('A', node.port)}
rules: ['MATCH,A']
''');
  final backend = ConcordService(const String.fromEnvironment('CONCORD_CORE'));
  addTearDown(backend.close);
  await backend.start();
  await backend.initialize(home.path);
  final port = await reserveLoopbackPort();
  await backend.setupConfig(
    SetupParams(
      base: SetupBase(path: path, overlay: 'mode: global\nmixed-port: $port'),
      selectedMap: const {},
      options: const CoreOptions(testUrl: 'http://127.0.0.1/'),
    ),
  );
  final params = OutboundIpParams(
    urls: ['http://127.0.0.1:${target.port}/'],
    timeout: 3000,
  );
  expect((await backend.outboundIp(params)).error, isNotNull);
  expect(hits, isEmpty);

  await backend.startListener();
  final route = await backend.watchRoute(true);
  expect(route.running, isTrue);
  final answer = await backend.outboundIp(params);
  expect(answer.body, '1.1.1.1');
  expect(answer.chains.first, 'A');
  expect(answer.coreEpoch, route.coreEpoch);
  expect(hits, isNot(contains('direct')));
}

Future<void> _leftServer() async {
  final home = await Directory.systemTemp.createTemp('concord-list-');
  addTearDown(() => home.delete(recursive: true));
  final list = File(p.join(home.path, 'providers', 'sub.yaml'));
  await list.create(recursive: true);
  Future<void> listed(int servers) => list.writeAsString(
    'proxies:\n'
    '${[for (var i = 1; i <= servers; i++) '  - ${_node('P$i', i + 1)}\n'].join()}',
  );
  await listed(2);
  final path = p.join(home.path, 'saved.yaml');
  await File(path).writeAsString('''
proxies:
  - ${_node('A', 1)}
proxy-providers:
  sub: {type: file, path: providers/sub.yaml}
rules: ['MATCH,Myntra']
''');
  final backend = ConcordService(const String.fromEnvironment('CONCORD_CORE'));
  addTearDown(backend.close);
  await backend.start();
  await backend.initialize(home.path);
  final params = SetupParams(
    base: SetupBase(
      path: path,
      overlay:
          'mode: global\nmixed-port: 0\n'
          'proxy-providers: {sub: {type: file, path: ${jsonEncode(list.path)}}}',
    ),
    selectedMap: const {'Myntra': 'P2'},
    options: const CoreOptions(testUrl: 'http://127.0.0.1/'),
  );
  Future<Object?> now() async =>
      ((await backend.getProxies()).proxies['Myntra'] as Map)['now'];
  await backend.setupConfig(params);
  expect(backend.shortfalls.droppedLists, isEmpty);
  expect(await now(), 'P2');
  await listed(1);
  await backend.setupConfig(params);
  expect(await now(), 'Myntra Blocked');
  expect(await backend.profileSelections(path), {'Myntra': 'P2'});
}

Future<void> _listDownload() async {
  final home = await Directory.systemTemp.createTemp('concord-fetch-');
  addTearDown(() => home.delete(recursive: true));
  final hits = <String>[];
  final origin = await _origin(hits);
  final node = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(node.close);
  final asked = Completer<void>();
  node.listen((socket) {
    if (!asked.isCompleted) asked.complete();
    socket.destroy();
  });
  final path = p.join(home.path, 'saved.yaml');
  await File(path).writeAsString('''
proxies:
  - ${_node('A', node.port)}
rules: ['RULE-SET,set,A', 'MATCH,A']
''');
  final backend = ConcordService(const String.fromEnvironment('CONCORD_CORE'));
  addTearDown(backend.close);
  await backend.start();
  await backend.initialize(home.path);
  await backend.setupConfig(
    SetupParams(
      base: SetupBase(
        path: path,
        overlay:
            'mode: rule\nmixed-port: 0\n'
            'rule-providers: {set: {type: http, behavior: domain, format: text, '
            'url: "http://127.0.0.1:${origin.port}/"}}',
      ),
      selectedMap: const {},
      options: const CoreOptions(testUrl: 'http://127.0.0.1/'),
    ),
  );
  await backend.startListener();
  await asked.future.timeout(const Duration(seconds: 10));
  await Future<void>.delayed(const Duration(milliseconds: 500));
  expect(hits, isEmpty);
}

/// Only applied: a start would take this machine's routes.
Future<void> _lockedTun() async {
  final home = await Directory.systemTemp.createTemp('concord-locked-');
  addTearDown(() => home.delete(recursive: true));
  final path = p.join(home.path, 'saved.yaml');
  await File(path).writeAsString('''
proxies:
  - ${_node('A', 1, udp: true)}
tun: {enable: false, route-exclude-address: [0.0.0.0/0]}
rules: ['MATCH,A']
''');
  final backend = ConcordService(
    const String.fromEnvironment('CONCORD_CORE'),
    geodataPath: 'core/geodata',
    helper: FakeConcordHelper().helper,
  );
  addTearDown(backend.close);
  await backend.start();
  await backend.initialize(home.path);
  await backend.setLanAllowList(['192.168.1.0/24']);
  await backend.setupConfig(
    SetupParams(
      base: SetupBase(
        path: path,
        overlay: 'mode: rule\nmixed-port: 0\ntun: {enable: true}',
      ),
      selectedMap: const {},
      options: const CoreOptions(testUrl: 'http://127.0.0.1/'),
    ),
  );
  expect(
    (await backend.engineStates().first).phase,
    ConcordEnginePhase.configured,
  );
  final general = await backend.call('config.general');
  expect(general['tun'], containsPair('enable', true));
  expect(general['ipv6'], isFalse);
  final rules = (await backend.call('rule.list'))['rules'] as List;
  expect(rules.map((rule) => (rule as Map)['payload']).take(2), [
    '::/0',
    '192.168.1.0/24',
  ]);
}

Future<void> _selection() async {
  final home = await Directory.systemTemp.createTemp('selector-');
  addTearDown(() => home.delete(recursive: true));
  final hits = <String>[];
  final target = await _origin(hits);
  final a = await _endpoint('A', hits, target.port);
  final b = await _endpoint('B', hits, target.port);
  final file = await File('${home.path}/nodes.yaml').writeAsString('''
proxies:
  - ${_node('A', a.port)}
  - ${_node('B', b.port)}
rules: ['MATCH,DIRECT']
''');
  const core = ConcordDesktop(String.fromEnvironment('CONCORD_CORE'));
  final profile = await core.load(file.path);
  addTearDown(profile.close);
  Future<String> request() async {
    final client = HttpClient()
      ..findProxy = (_) => 'PROXY 127.0.0.1:${profile.port}';
    try {
      final req = await client.get('127.0.0.1', target.port, '/local');
      final response = await req.close().timeout(const Duration(seconds: 5));
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('HTTP ${response.statusCode}; hits=$hits');
      }
      return await utf8.decoder.bind(response).join();
    } finally {
      client.close(force: true);
    }
  }

  expect(profile.nodes, ['A', 'B']);
  expect(profile.selected, 'A');
  expect(await request(), 'A');
  await profile.select('B');
  expect(profile.selected, 'B');
  expect(await request(), 'B');
  await expectLater(profile.select('missing'), throwsStateError);
  expect(profile.selected, 'B');
  await b.close();
  try {
    await request();
    fail('Unavailable proxy returned a successful response');
  } on IOException {
    // Concord may close the connection before sending a response.
  }
  expect(profile.selected, 'B');
  expect(hits, ['A', 'B']);
  await profile.select('A');
  expect(await request(), 'A');
  await profile.close();
  await expectLater(request(), throwsA(isA<SocketException>()));
  expect(hits, ['A', 'B', 'A']);
}

Future<ConcordService> _started(Directory home) async {
  final backend = ConcordService(const String.fromEnvironment('CONCORD_CORE'));
  addTearDown(backend.close);
  await backend.start();
  await backend.initialize(home.path);
  return backend;
}

Future<Directory> _tempHome() async {
  final home = await Directory.systemTemp.createTemp('concord-leak-');
  addTearDown(() => home.delete(recursive: true));
  return home;
}

Future<void> _runProfile(
  ConcordService backend,
  Directory home,
  String profile, {
  String mode = 'rule',
  String overlay = '',
  SitePlan sites = const SitePlan(),
}) async {
  final path = p.join(home.path, 'saved.yaml');
  await File(path).writeAsString(profile);
  await backend.setupConfig(
    SetupParams(
      base: SetupBase(
        path: path,
        overlay: 'mode: $mode\n$overlay',
        sites: sites.toJson(),
      ),
      selectedMap: const {},
      options: const CoreOptions(testUrl: 'http://127.0.0.1/'),
    ),
  );
  await backend.startListener();
}

/// A guarded run as it is, but for the TUN, which would take this machine.
Future<void> _runGuarded(
  ConcordService backend,
  Directory home,
  Map<String, dynamic> profile, {
  SitePlan sites = const SitePlan(),
  Map<String, dynamic> own = const {},
}) async {
  final path = p.join(home.path, 'guarded.yaml');
  final routed = settleConcordFiles(
    routeConcordProfile(profile, guarded: true, sites: sites),
    home: home.path,
  );
  await File(path).writeAsString(
    jsonEncode({
      ...lockConcordNetwork(routed, device: '', strictRoute: false),
      'tun': const {'enable': false},
      ...own,
      'rules': [...?own['rules'] as List?, ...routed['rules'] as List],
    }),
  );
  await backend.apply(path);
  await backend.startEngine();
}

const _unsupported = {
  'name': 'Odd',
  'type': 'snell',
  'server': '127.0.0.1',
  'port': 1,
  'psk': 'x',
};

Future<void> _namedListDownload({required bool guarded}) async {
  final home = await _tempHome();
  final hits = <String>[];
  final origin = await _origin(hits);
  final node = await _endpoint('A', hits, origin.port);
  final list = {
    'type': 'http',
    'behavior': 'domain',
    'format': 'text',
    'url': 'http://127.0.0.1:${origin.port}/',
  };
  final lists = {
    'named': {...list, 'proxy': 'Odd'},
    'relayed': {...list, 'proxy': 'Chain', 'url': '${list['url']}relayed'},
    'untyped': {...list, 'url': '${list['url']}untyped'}..remove('type'),
  };
  final profile = {
    'proxies': [
      _unsupported,
      loadPlainYaml(_node('A', node.port)) as Map<String, dynamic>,
    ],
    'proxy-groups': [
      {
        'name': 'Myntra',
        'type': 'select',
        'use': ['nested'],
      },
      {
        'name': 'Chain',
        'type': 'relay',
        'proxies': ['A', 'A'],
      },
    ],
    'proxy-providers': {
      'nested': {
        'type': 'inline',
        'payload': [loadPlainYaml(_node('N', node.port))],
      },
    },
    'rule-providers': lists,
    'rules': [
      for (final name in lists.keys) 'RULE-SET,$name,A',
      guarded ? 'MATCH,Myntra' : 'MATCH,A',
    ],
  };
  final backend = await _started(home);
  if (guarded) {
    await _runGuarded(backend, home, profile);
  } else {
    await _runProfile(
      backend,
      home,
      jsonEncode(profile),
      overlay:
          'mixed-port: 0\n'
          'proxy-providers: ${jsonEncode(profile['proxy-providers'])}\n'
          'rule-providers: ${jsonEncode(lists)}',
    );
    expect(backend.shortfalls.skippedNodes, ['Odd']);
    expect(backend.shortfalls.unfetchedRuleSets, ['named', 'relayed']);
  }
  await _until(() async => hits.length >= (guarded ? lists.length : 1));
  await Future<void>.delayed(const Duration(milliseconds: 500));
  expect(hits, List.filled(guarded ? lists.length : 1, 'A'));
}

/// A host the run of a test sends directly to a server on this machine, so that
/// one which should not be is told apart from one that fails.
const _open = 'open.example';
const _openNames = {
  'hosts': {'*.example': '127.0.0.1'},
  'dns': {
    'enable': true,
    'use-hosts': true,
    'nameserver': ['127.0.0.1:1'],
  },
};

Future<void> _runWithSites(
  ConcordService backend,
  Directory home,
  Map<String, dynamic> profile,
  SiteRules rules, {
  required bool guarded,
  required int port,
}) async {
  final sites = planSiteRules(
    rules,
    profileId: 1,
    outbounds: SiteOutbounds.fromJson(
      profileOutboundsOf(profile),
      nested: profile['proxy-providers'] != null,
      matchTarget: lastMatchTarget((profile['rules'] as List).cast()),
    ),
    isMobile: false,
  );
  if (guarded) {
    return _runGuarded(
      backend,
      home,
      profile,
      sites: sites,
      own: {
        'mixed-port': port,
        ..._openNames,
        'rules': const ['DOMAIN,$_open,DIRECT'],
      },
    );
  }
  const overlaid = ['listeners', 'proxy-providers', 'rule-providers'];
  await _runProfile(
    backend,
    home,
    jsonEncode({
      for (final MapEntry(:key, :value) in profile.entries)
        if (!overlaid.contains(key)) key: value,
      'rules': ['DOMAIN,$_open,DIRECT', ...profile['rules'] as List],
    }),
    overlay: [
      'mixed-port: $port',
      for (final MapEntry(:key, :value) in {
        ..._openNames,
        for (final key in overlaid) key: ?profile[key],
      }.entries)
        '$key: ${jsonEncode(value)}',
    ].join('\n'),
    sites: sites,
  );
}

/// While the list is on its way there is no server, and a site waits for one.
Future<void> _sitesOfLists({required bool guarded}) async {
  final home = await _tempHome();
  final hits = <String>[];
  final origin = await _origin(hits);
  final node = await _endpoint('P', hits, origin.port);
  final list = 'proxies:\n  - ${_node('P', node.port)}\n';
  final asked = Completer<void>();
  final arrives = Completer<void>();
  final lists = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => lists.close(force: true));
  lists.listen((request) async {
    if (!asked.isCompleted) asked.complete();
    await arrives.future;
    request.response.write(list);
    await request.response.close();
  });
  final port = await reserveLoopbackPort();
  final backend = await _started(home);
  const target = SiteTarget('P', profile: 1);
  const sites = {
    'server.example': (to: SiteRoute.server, target: target),
    'group.example': (to: SiteRoute.server, target: SiteTarget('Mine')),
    'home.example': (to: SiteRoute.home, target: null),
    'ads.example': (to: SiteRoute.block, target: null),
  };
  Future<void> run() => _runWithSites(
    backend,
    home,
    {
      'proxy-groups': [
        {
          'name': 'Mine',
          'type': 'select',
          'use': ['sub'],
        },
      ],
      'proxy-providers': {
        'sub': {
          'type': 'http',
          'path': 'providers/sub',
          'url': 'http://127.0.0.1:${lists.port}/',
        },
      },
      'rules': ['MATCH,Mine'],
    },
    SiteRules(
      rules: [
        for (final (index, MapEntry(:key, :value)) in sites.entries.indexed)
          SiteRule(
            id: index + 1,
            site: key,
            to: value.to,
            target: value.target,
          ),
      ],
    ),
    guarded: guarded,
    port: port,
  );
  Future<Map<String, String>> exits() async => {
    for (final site in [...sites.keys, 'other.example', _open])
      site: await _askThrough(port, site, origin.port),
  };

  await run();
  if (!guarded) await asked.future.timeout(const Duration(seconds: 10));
  expect(await exits(), {
    for (final site in [...sites.keys, 'other.example']) site: 'refused',
    _open: 'direct',
  });
  expect(asked.isCompleted, !guarded);
  expect(hits, ['direct']);

  arrives.complete();
  if (guarded) {
    final saved = File(p.join(home.path, 'providers', 'sub'));
    await saved.create(recursive: true);
    await saved.writeAsString(list);
    await run();
  }
  await _until(
    () async => (await backend.getProxies()).proxies.containsKey('P'),
  );
  expect(await exits(), {
    for (final site in [...sites.keys, 'other.example']) site: 'P',
    'ads.example': 'refused',
    _open: 'direct',
  });
}

/// A server of a kind the Core lacks, lists that download by it, ways in that
/// leave by it, and rules the Core is not given as they are written.
Future<void> _sitesBesideGaps({required bool guarded}) async {
  final home = await _tempHome();
  final hits = <String>[];
  final origin = await _origin(hits);
  final a = await _endpoint('A', hits, origin.port);
  final b = await _endpoint('B', hits, origin.port);
  final [port, door, odd] = [
    for (var i = 0; i < 3; i++) await reserveLoopbackPort(),
  ];
  final list = {
    'type': 'http',
    'behavior': 'domain',
    'format': 'text',
    'url': 'http://127.0.0.1:${origin.port}/',
  };
  final backend = await _started(home);
  final program = p.basename(Platform.resolvedExecutable).toUpperCase();
  await _runWithSites(
    backend,
    home,
    {
      'proxies': [
        loadPlainYaml(_node('A', a.port)),
        loadPlainYaml(_node('B', b.port)),
        _unsupported,
      ],
      'proxy-groups': [
        {
          'name': 'Pick',
          'type': 'select',
          'proxies': ['A', 'DIRECT'],
        },
        {
          'name': 'Lost',
          'type': 'select',
          'proxies': ['Odd', 'DIRECT'],
        },
      ],
      'rule-providers': {
        'odd': {...list, 'proxy': 'Odd'},
        'gone': {...list, 'url': '${list['url']}gone', 'proxy': 'Gone'},
      },
      'listeners': [
        {'name': 'door', 'type': 'mixed', 'port': door, 'proxy': 'B'},
        {'name': 'odd', 'type': 'mixed', 'port': odd, 'proxy': 'Odd'},
      ],
      'rules': ['RULE-SET,odd,DIRECT', 'RULE-SET,gone,DIRECT', 'MATCH,Pick'],
    },
    SiteRules(
      rules: [
        for (final (index, name) in const ['B', 'Odd', 'Lost', 'Pick'].indexed)
          SiteRule(
            id: index + 1,
            site: '${name.toLowerCase()}.example',
            to: SiteRoute.server,
            target: SiteTarget(name),
          ),
        const SiteRule(id: 5, site: 'home.example', to: SiteRoute.home),
        const SiteRule(id: 6, site: 'ads.example', to: SiteRoute.block),
      ],
      frozen: [
        for (final (index, head) in [
          'AND,((PROCESS-NAME,$program),(DOMAIN-SUFFIX,program.example))',
          r'DOMAIN-REGEX,^z{1,3}\.example$',
          'DSCP,46',
        ].indexed)
          FrozenRule(id: index + 7, head: head, to: SiteRoute.block),
      ],
    ),
    guarded: guarded,
    port: port,
  );

  const expected = {
    'b.example': 'B',
    'www.b.example': 'B',
    'odd.example': 'refused',
    'lost.example': 'refused',
    'pick.example': 'A',
    'home.example': 'A',
    'ads.example': 'refused',
    'program.example': 'refused',
    'zzz.example': 'refused',
    'zzzz.example': 'A',
    'other.example': 'A',
  };
  expect({
    for (final site in expected.keys)
      site: await _askThrough(port, site, origin.port),
  }, expected);
  for (final site in ['pick.example', 'other.example', 'ads.example']) {
    expect(
      await _askThrough(door, site, origin.port),
      guarded ? 'closed' : 'B',
    );
    expect(
      await _askThrough(odd, site, origin.port),
      guarded ? 'closed' : 'refused',
    );
  }
  await Future<void>.delayed(const Duration(milliseconds: 500));
  expect(hits, isNot(contains('direct')));
  expect(await _askThrough(port, _open, origin.port), 'direct');
}

/// What the form offered but for the lists the Core downloads, and what it
/// cannot read, which must not have it refuse the others.
const _olderLines = [
  'DOMAIN-SUFFIX,ads.example,REJECT',
  'DOMAIN,tokyo.example,B',
  'DOMAIN-SUFFIX,bank.example,DIRECT',
  'DOMAIN-SUFFIX,lost.example,Nowhere',
  'DOMAIN-SUFFIX,filter.example,Filter',
  'DOMAIN-KEYWORD,keyword,REJECT',
  'DOMAIN-WILDCARD,*.wild.example,REJECT',
  r'DOMAIN-REGEX,^(?=x)x\.example$,REJECT',
  'DOMAIN-REGEX,(,REJECT',
  'GEOIP,CN,DIRECT',
  'IP-CIDR,203.0.113.0/24,REJECT,no-resolve',
  'IP-CIDR,198.51.100.0/24,REJECT',
  'IP-CIDR,nonsense,REJECT',
  'IP-CIDR6,2001:db8::/32,REJECT',
  'IP-SUFFIX,8.8.8.8/24,REJECT',
  'SRC-IP-CIDR,192.0.2.0/24,REJECT',
  'DST-PORT,65000-70000,REJECT',
  'DST-PORT,6881/6889,REJECT',
  'SRC-PORT,x,REJECT',
  'PROCESS-NAME,nobody,REJECT',
  'PROCESS-PATH,/nowhere,B',
  'PROCESS-NAME-REGEX,[,REJECT',
  'NETWORK,icmp,REJECT',
  'UID,4242424,REJECT',
  'DSCP,46,REJECT',
  'IN-PORT,1,REJECT',
  'IN-TYPE,SOCKS5,REJECT',
  'IN-USER,nobody,REJECT',
  'IN-NAME,nobody,REJECT',
  'RULE-SET,gone,REJECT',
  'AND,((DOMAIN,both.example),(NETWORK,TCP)),REJECT',
  'NOT,((DOMAIN,a.example),(DOMAIN,b.example)),REJECT',
  'OR,((DOMAIN,odd.example),(FUTURE,x)),REJECT',
  'SUB-RULE,(NETWORK,tcp),sub',
  'MATCH,DIRECT',
];

/// These look names up at the DNS server of a run, which a test has none of.
final _asksForAddress = RegExp(r'^(GEOIP|IP-)(?!.*no-resolve)');

Future<void> _olderRules({required bool guarded}) async {
  final home = await _tempHome();
  final hits = <String>[];
  final origin = await _origin(hits);
  final a = await _endpoint('A', hits, origin.port);
  final b = await _endpoint('B', hits, origin.port);
  final port = await reserveLoopbackPort();
  final backend = await _started(home);
  final lines = _olderLines.indexed.toList();
  for (final taken in [
    lines,
    lines.whereNot((line) => _asksForAddress.hasMatch(line.$2)).toList(),
  ]) {
    final (:rules, news: _) = carryLegacyRules(
      const SiteRules(),
      legacyRules(
        [for (final (id, line) in taken) legacyRow(id, line)],
        [legacyProfile(1)],
      ),
      isMobile: false,
    );
    expect(
      {
        for (final rule in rules.rules) rule.from,
        for (final rule in rules.frozen) rule.from,
        for (final rule in rules.dropped) rule.from,
      },
      {for (final (id, _) in taken) id},
    );
    await _runWithSites(
      backend,
      home,
      {
        'proxies': [
          loadPlainYaml(_node('A', a.port)),
          loadPlainYaml(_node('B', b.port)),
        ],
        'proxy-groups': [
          {
            'name': 'Pick',
            'type': 'select',
            'proxies': ['A', 'B'],
          },
          {
            'name': 'Filter',
            'type': 'select',
            'proxies': ['DIRECT', 'REJECT'],
          },
        ],
        'rules': ['MATCH,Pick'],
      },
      rules,
      guarded: guarded,
      port: port,
    );
  }
  const expected = {
    'www.ads.example': 'refused',
    'tokyo.example': 'B',
    'www.bank.example': 'A',
    'lost.example': 'A',
    'filter.example': 'A',
    'akeyword.example': 'refused',
    'www.wild.example': 'refused',
    'both.example': 'refused',
    'other.example': 'A',
  };
  expect({
    for (final site in expected.keys)
      site: await _askThrough(port, site, origin.port),
  }, expected);
  expect(hits, isNot(contains('direct')));
}

String _listOverlay(int port) =>
    'mixed-port: 0\n'
    'proxy-providers: {sub: {type: http, path: providers/sub, interval: 1, '
    'url: "http://127.0.0.1:$port/"}}';

Future<HttpServer> _listOrigin(List<String> hits) async {
  final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => origin.close(force: true));
  origin.listen((request) async {
    hits.add('direct');
    request.response.write('proxies:\n  - ${_node('P', 1)}\n');
    await request.response.close();
  });
  return origin;
}

Future<void> _firstLists() async {
  final home = await _tempHome();
  final hits = <String>[];
  final origin = await _listOrigin(hits);
  final backend = await _started(home);
  const rules = "rules: ['MATCH,Myntra']\n";
  for (final profile in [
    "proxy-groups: [{name: Mine, type: select, use: [sub]}]\nrules: ['MATCH,Mine']\n",
    'proxies: [${jsonEncode(_unsupported)}]\n$rules',
  ]) {
    hits.clear();
    final saved = File(p.join(home.path, 'providers', 'sub'));
    if (saved.existsSync()) saved.deleteSync();
    await _runProfile(
      backend,
      home,
      profile,
      overlay: _listOverlay(origin.port),
    );
    await _until(
      () async => (await backend.getProxies()).proxies.containsKey('P'),
    );
    expect(hits, ['direct']);
    Future<Object?> way() async => [
      for (final group
          in (await backend.call('proxy.groups'))['groups'] as List)
        if ((group as Map)['name'] == concordFirstListGroup) group['now'],
    ].firstOrNull;
    await _until(() async => await way() == 'Myntra');
    await expectLater(backend.updateExternalProvider('sub'), throwsA(anything));
    expect(hits, ['direct'], reason: profile);
    expect(
      await backend.profileSelections(p.join(home.path, 'saved.yaml')),
      isEmpty,
    );
    await backend.stopListener();
  }
}

Future<void> _guardedLists() async {
  final home = await _tempHome();
  final hits = <String>[];
  final origin = await _listOrigin(hits);
  final backend = await _started(home);
  for (final proxies in [
    const <Object?>[],
    const [_unsupported],
  ]) {
    await _runGuarded(backend, home, {
      ...loadPlainYaml(_listOverlay(origin.port)) as Map<String, dynamic>,
      'proxies': proxies,
      'rules': ['MATCH,Myntra'],
    });
    await expectLater(backend.updateExternalProvider('sub'), throwsA(anything));
    expect(hits, isEmpty);
  }
}

Future<void> _listenerExits() async {
  final home = await _tempHome();
  final hits = <String>[];
  final origin = await _origin(hits);
  final a = await _endpoint('A', hits, origin.port);
  final ports = [for (var i = 0; i < 6; i++) await reserveLoopbackPort()];
  final backend = await _started(home);
  await _runProfile(
    backend,
    home,
    '''
proxies:
  - ${_node('A', a.port)}
  - ${jsonEncode(_unsupported)}
sub-rules:
  only: ['DST-PORT,${origin.port},A']
  other: ['DST-PORT,1,A']
rules: ['MATCH,DIRECT']
''',
    overlay:
        '''
mixed-port: 0
listeners:
  - {name: same, type: mixed, port: ${ports[0]}, proxy: A}
  - {name: same, type: mixed, port: ${ports[1]}}
  - {name: sub, type: mixed, port: ${ports[2]}, rule: only}
  - {name: 'a,b', type: mixed, port: ${ports[3]}, rule: other}
  - {name: odd, type: mixed, port: ${ports[4]}, proxy: Odd}
  - {name: gone, type: mixed, port: ${ports[5]}, rule: gone}
''',
  );
  Future<String> by(int port) async {
    hits.clear();
    final client = HttpClient()..findProxy = (_) => 'PROXY 127.0.0.1:$port';
    try {
      final request = await client.get('127.0.0.1', origin.port, '/');
      final response = await request.close();
      await response.drain<void>();
    } finally {
      client.close(force: true);
    }
    return hits.isEmpty ? 'refused' : hits.single;
  }

  expect(
    [for (final port in ports) await by(port)],
    ['A', 'direct', 'A', 'refused', 'refused', 'refused'],
  );
}

/// Answers no query, and notes the names asked for.
Future<int> _nameServer(List<String> asked) async {
  final server = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(server.close);
  server.listen((_) {
    final query = server.receive();
    if (query == null) return;
    final labels = <String>[];
    for (var at = 12; query.data[at] != 0; at += query.data[at] + 1) {
      labels.add(
        ascii.decode(query.data.sublist(at + 1, at + 1 + query.data[at])),
      );
    }
    asked.add(labels.join('.'));
    server.send(
      [...query.data.take(2), 0x81, 0x80, ...query.data.skip(4)],
      query.address,
      query.port,
    );
  });
  return server.port;
}

/// For `cover.test`. Nobody has the key, and what opens a connection tells.
const _echKeys =
    'AEX+DQBBCQAgACAv/51SJiM9xx2baL8Z1OatMIaKoSa5uJj/u6gq75YOaAAMAAEAAQABAAIA'
    'AQADAApjb3Zlci50ZXN0AAA=';

Future<void> _hiddenNames() async {
  final home = await _tempHome();
  final said = <List<int>>[];
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(server.close);
  server.listen((socket) {
    final hello = <int>[];
    said.add(hello);
    socket.listen((bytes) {
      hello.addAll(bytes);
      if (hello.length >= 5 && hello.length >= 5 + hello[3] * 256 + hello[4]) {
        socket.destroy();
      }
    }, onError: (_) {});
  });
  final asked = <String>[];
  final names = '127.0.0.1:${await _nameServer(asked)}';
  final port = await reserveLoopbackPort();
  Map<String, Object> node(String name, Map<String, Object> ech) => {
    'name': name,
    'type': 'trojan',
    'server': '127.0.0.1',
    'port': server.port,
    'password': 'x',
    'sni': 'hidden.test',
    ...ech,
  };
  final keyed = node('Keyed', {
    'ech-opts': {'enable': true, 'config': _echKeys},
  });
  final backend = await _started(home);
  await _runProfile(
    backend,
    home,
    jsonEncode({
      'proxies': [
        keyed,
        node('Written', {
          'ECH-Opts': {'Enable': true, 'Config': _echKeys},
        }),
        node('Keyless', {
          'ech-opts': {'enable': true},
        }),
        {...keyed, 'name': 'Unable', 'type': 'hysteria2'},
        {
          ...keyed,
          'name': 'No TLS',
          'type': 'vless',
          'uuid': standInUuid,
          'network': 'ws',
          'ws-opts': {
            'headers': {'Host': 'hidden.test'},
          },
        },
        {
          ...keyed,
          'name': 'Misplaced',
          'type': 'ss',
          'cipher': 'aes-128-gcm',
          'plugin': 'v2ray-plugin',
          'plugin-opts': {
            'mode': 'websocket',
            'tls': true,
            'host': 'hidden.test',
          },
        },
        node('Unread', {
          'ech-opts': {'enable': 1.0, 'config': _echKeys},
        }),
      ],
      'proxy-groups': [
        {
          'name': 'Mine',
          'type': 'select',
          'proxies': ['Keyed', 'Written', 'Nested', 'Keyless'],
          'use': ['list'],
        },
      ],
      'rules': ['MATCH,Mine'],
    }),
    overlay:
        'mixed-port: $port\n'
        'dns: {enable: true, respect-rules: true, nameserver: ["$names"], '
        'proxy-server-nameserver: ["$names", '
        '"https://127.0.0.1:${server.port}/dns-query"], '
        'nameserver-policy: {"+.test": "$names"}}\n'
        'proxy-providers: {list: {type: inline, payload: '
        '[${jsonEncode({...keyed, 'name': 'Nested'})}]}}',
  );
  expect(backend.shortfalls.skippedNodes, [
    'Unable',
    'No TLS',
    'Misplaced',
    'Unread',
  ]);
  for (final name in ['Keyed', 'Written', 'Nested', 'Keyless']) {
    said.clear();
    asked.clear();
    await backend.selectProfileProxy(
      p.join(home.path, 'saved.yaml'),
      ChangeProxyParams(groupName: 'Mine', proxyName: name),
    );
    expect(await _askThrough(port, '192.0.2.1', 80), 'refused', reason: name);
    expect(asked, isEmpty, reason: name);
    expect(said, isNotEmpty, reason: name);
    final hello = latin1.decode([for (final bytes in said) ...bytes]);
    expect(hello, isNot(contains('hidden.test')), reason: name);
    // Without a key it only got to ask for one, here as well.
    expect(hello.contains('cover.test'), name != 'Keyless', reason: name);
  }
}

Future<void> _lostNameServer() async {
  final home = await _tempHome();
  final hits = <String>[];
  final origin = await _origin(hits);
  final a = await _endpoint('A', hits, origin.port);
  final asked = <String>[];
  final names = '127.0.0.1:${await _nameServer(asked)}';
  final port = await reserveLoopbackPort();
  final backend = await _started(home);
  await _runProfile(
    backend,
    home,
    jsonEncode({
      'proxies': [loadPlainYaml(_node('A', a.port)), _unsupported],
      'rules': ['DOMAIN,sent.test,A', 'MATCH,DIRECT'],
    }),
    overlay:
        'mixed-port: $port\n'
        'dns: {enable: true, nameserver: ["$names#Odd"], '
        'fallback: ["$names#Gone"], default-nameserver: ["$names"]}',
  );
  expect(backend.shortfalls.refusedResolvers, ['nameserver', 'fallback']);
  expect(await _askThrough(port, 'localtest.me', origin.port), 'refused');
  expect(hits, isEmpty);
  expect(asked, isEmpty);
  expect(await _askThrough(port, 'sent.test', origin.port), 'A');

  await _runProfile(
    backend,
    home,
    jsonEncode({
      'proxies': [loadPlainYaml(_node('Shut', 1))],
      'proxy-groups': [
        {
          'name': 'Final=Shut',
          'type': 'select',
          'proxies': ['Shut'],
        },
      ],
      'rules': ['DOMAIN,localtest.me,DIRECT', 'MATCH,Final=Shut'],
    }),
    overlay:
        'mixed-port: $port\n'
        'dns: {enable: true, nameserver: ["$names#RULES"]}\n'
        'proxy-providers: {list: {type: inline, filter: "(?<!x)A", payload: '
        '[${_node('B', 1)}]}}',
  );
  expect(await _askThrough(port, 'localtest.me', origin.port), 'refused');
  expect(asked, isEmpty);
  expect(backend.shortfalls.changedLists, [contains('filter')]);
}

Future<String?> _through(int port, int target, {String login = ''}) async {
  final client = HttpClient()
    ..findProxy = (_) =>
        'PROXY $login${login.isEmpty ? '' : '@'}127.0.0.1:$port';
  try {
    final request = await client.get('127.0.0.1', target, '/');
    final response = await request.close().timeout(const Duration(seconds: 8));
    return response.statusCode == HttpStatus.ok
        ? await utf8.decoder.bind(response).join()
        : null;
  } on HttpException {
    return null;
  } on TimeoutException {
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<void> _chained() async {
  final home = await _tempHome();
  final hits = <String>[];
  final target = (await _origin(hits)).port;
  final hop = await _hop('Hop', hits);
  final servers = {
    for (final kind in StandInKind.values)
      kind: (await _endpoint(kind.name, hits, target, kind: kind)).port,
  };
  const broken = {
    'Lost': 'Nowhere',
    'Unread': 'Odd',
    'Emptied': 'Nothing',
    'Turned away': 'REJECT',
    'Around': 'Around',
  };
  final backend = await _started(home);
  final port = await reserveLoopbackPort();
  await _runProfile(backend, home, mode: 'global', overlay: 'mixed-port: $port', '''
proxies:
  - ${_node('Hop', hop.port)}
  - ${jsonEncode(_unsupported)}
  - {name: Plain, type: direct}
${[
    for (final MapEntry(key: kind, value: port) in servers.entries) ...[kind.node(kind.name, port), kind.node('${kind.name} behind', port, behind: 'Hop')],
    for (final MapEntry(:key, :value) in broken.entries) StandInKind.vless.node(key, servers[StandInKind.vless]!, behind: value),
  ].map((node) => '  - ${jsonEncode(node)}').join('\n')}
proxy-groups:
  - {name: Nothing, type: select, proxies: [Odd]}
rules: ['MATCH,vless']
''');
  Future<String?> by(String name) async {
    hits.clear();
    await backend.selectProfileProxy(
      p.join(home.path, 'saved.yaml'),
      ChangeProxyParams(groupName: 'Myntra', proxyName: name),
    );
    return _through(port, target);
  }

  for (final StandInKind(:name) in servers.keys) {
    expect(await by(name), name);
    expect(hits, [name]);
    expect(await by('$name behind'), name);
    expect(hits, ['Hop', name]);
  }
  final offered =
      ((await backend.getProxies()).proxies['Myntra'] as Map)['all'] as List;
  expect(offered, containsAll(broken.keys));
  expect(offered, isNot(contains('Plain')));
  for (final name in broken.keys) {
    expect(await by(name), isNull, reason: name);
    expect(hits, isEmpty, reason: name);
  }
  await hop.close();
  for (final StandInKind(:name) in servers.keys) {
    expect(await by('$name behind'), isNull, reason: name);
    expect(hits, isEmpty, reason: name);
  }

  // A run on servers turns a profile without one down.
  await backend.stopListener();
  await _runProfile(backend, home, overlay: 'mixed-port: $port', '''
proxies: [{name: Plain, type: direct}]
rules: ['MATCH,Plain']
''');
  expect(await _through(port, target), 'direct');
}

Future<void> _linkList() async {
  final home = await _tempHome();
  final hits = <String>[];
  final target = (await _origin(hits)).port;
  final backend = await _started(home);
  final core = CoreController.concord(
    const String.fromEnvironment('CONCORD_CORE'),
  );
  addTearDown(core.close);
  await core.start();
  await core.init(0);
  final (user, password) = standInLogin;
  final servers = [
    for (final (name, kind) in [
      for (final kind in StandInKind.values) (kind.name, kind),
      ('vless-01', StandInKind.vless),
    ])
      (name, kind, (await _endpoint(name, hits, target, kind: kind)).port),
  ];
  const unread = ['tuic', 'anytls', 'hysteria', 'ssr'];
  final links = [
    for (final (_, kind, port) in servers) ...[
      kind == StandInKind.vless
          ? 'vless://$standInUuid@127.0.0.1:$port#vless'
          : '${kind.name}://$user:$password@127.0.0.1:$port#${kind.name}',
      '${unread[port % unread.length]}://$user@node.test:1#skipped',
    ],
  ];
  final path = p.join(home.path, 'saved.yaml');
  final port = await reserveLoopbackPort();
  for (final text in [
    links.join('\n'),
    base64.encode(utf8.encode(links.join('\n'))),
  ]) {
    await File(path).writeAsString(text);
    expect(await core.validateProfile(path), isNull);
    final saved = loadPlainYaml(await File(path).readAsString()) as Map;
    expect((saved['proxies'] as List).map((node) => (node as Map)['name']), [
      ...['vless', 'skipped', 'http', 'skipped-01'],
      ...['socks5', 'skipped-02', 'vless-01', 'skipped-03'],
    ]);
    await _runProfile(
      backend,
      home,
      await File(path).readAsString(),
      overlay: 'mixed-port: $port',
    );
    expect(backend.shortfalls.skippedNodes, [
      for (var i = 0; i < servers.length; i++)
        i == 0 ? 'skipped' : 'skipped-0$i',
    ]);
    for (final (name, _, _) in servers) {
      hits.clear();
      await backend.selectProfileProxy(
        path,
        ChangeProxyParams(groupName: 'Myntra', proxyName: name),
      );
      expect(await _through(port, target), name);
      expect(hits, [name]);
    }
  }
}

Future<void> _unknownRules() async {
  final hits = <String>[];
  final target = (await _origin(hits)).port;
  final port = await reserveLoopbackPort();
  final home = await _tempHome();
  final backend = await _started(home);
  for (final (rules, answer, refuses) in [
    (['MATCH,DIRECT'], 'direct', false),
    (['IP-CIDR,127.0.0.1/32,PASS', 'MATCH,DIRECT'], 'direct', false),
    (['NO-SUCH-RULE,x,A', 'MATCH,DIRECT'], null, true),
    (['IP-CIDR,127.0.0.1/32,Gone', 'MATCH,DIRECT'], null, true),
  ]) {
    hits.clear();
    await _runProfile(backend, home, overlay: 'mixed-port: $port', '''
proxies:
  - ${_node('A', 1)}
rules: ${jsonEncode(rules)}
''');
    expect(await _through(port, target), answer, reason: '$rules');
    expect(hits, answer == null ? isEmpty : isNotEmpty, reason: '$rules');
    expect(backend.shortfalls.refusesByRule, refuses, reason: '$rules');
  }
}

/// Each patch the app sends tells the whole of its settings.
Future<void> _localPorts() async {
  final home = await _tempHome();
  final target = (await _origin([])).port;
  final backend = await _started(home);
  final [port, own, asking] = [
    for (var i = 0; i < 3; i++) await reserveLoopbackPort(),
  ];
  Future<void> run({
    required bool listeners,
    String logins = '',
  }) => _runProfile(
    backend,
    home,
    "rules: ['MATCH,DIRECT']",
    overlay:
        'mixed-port: $port\nbind-address: 127.0.0.1\n$logins'
        '${listeners ? 'listeners:\n'
                  '  - {name: asking, type: mixed, listen: 127.0.0.1, '
                  "port: $asking, authentication: ['me:secret']}\n"
                  '  - {name: own, type: mixed, listen: 127.0.0.1, port: $own, '
                  'users: [{username: you, password: hidden}]}' : ''}',
  );
  final outside = [
    for (final device in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    ))
      // What goes to another TUN is for the program behind it.
      if (!device.name.startsWith('utun'))
        for (final address in device.addresses) address.address,
  ];
  Future<String?> from(int port, {String as = ''}) =>
      _through(port, target, login: as);
  // Windows tries a closed port again for two seconds.
  Future<bool> answers(String host) =>
      Socket.connect(
        host,
        port,
        timeout: const Duration(milliseconds: 500),
      ).then((socket) {
        socket.destroy();
        return true;
      }, onError: (_) => false);

  for (final listeners in [true, false]) {
    for (final logins in <List<String>>[
      const [],
      const ['me:secret'],
    ]) {
      await run(
        listeners: listeners,
        logins: 'authentication: ${jsonEncode(logins)}\n',
      );
      for (final lan in [null, true, false]) {
        if (lan != null) {
          await backend.updateConfig(
            PatchClashConfig(mixedPort: port, allowLan: lan).toUpdateParams(
              authentication: logins,
              options: const CoreOptions(testUrl: 'http://127.0.0.1/'),
            ),
          );
        }
        expect(await answers('127.0.0.1'), isTrue);
        final open = await Future.wait(outside.map(answers));
        expect(open, isNot(contains(true)), reason: '$lan');
        expect(await from(port), logins.isEmpty ? 'direct' : isNull);
        expect(await from(port, as: 'me:secret'), 'direct');
        if (!listeners) continue;
        for (final (port, login, other) in [
          (asking, 'me:secret', 'you:hidden'),
          (own, 'you:hidden', 'me:secret'),
        ]) {
          expect(await from(port), isNull);
          expect(await from(port, as: other), isNull);
          expect(await from(port, as: login), 'direct');
        }
      }
    }
  }
}

Future<void> _telemetry() async {
  final temp = await _tempHome();
  final profileFile = File('${temp.path}/profile.yaml');
  await profileFile.writeAsString(
    'proxies:\n'
    '  - name: NodeA\n'
    '    type: ss\n'
    '    server: 127.0.0.1\n'
    '    port: 1080\n'
    '    cipher: aes-128-gcm\n'
    '    password: test\n',
  );
  const concord = ConcordDesktop(String.fromEnvironment('CONCORD_CORE'));
  final profile = await concord.load(profileFile.path);
  try {
    final telemetry = profile.telemetry!;
    final memory = await telemetry.getMemoryStats();
    expect(memory.rss, greaterThan(0));
    final rules = RuleTable.fromJson(await telemetry.getRulesRaw());
    expect(rules.length, greaterThan(0));
    final route = await telemetry.watchRoute(true);
    expect(route.running, isTrue);
    await telemetry.startLog(level: LogLevel.info);
    await telemetry.clearDnsCache();
    await telemetry.resetTraffic();
    await telemetry.stopLog();
    await telemetry.watchRoute(false);
  } finally {
    await profile.close();
  }
}

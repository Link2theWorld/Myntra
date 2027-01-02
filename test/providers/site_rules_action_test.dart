import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/proxy.dart';
import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/common/yaml.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/concord_service.dart';
import 'package:fl_clash/core/desktop/concord_session_rpc.dart';
import 'package:fl_clash/core/desktop/lifecycle.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/site_rules.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod/riverpod.dart';

import '../core/desktop/fake_concord_helper.dart';
import '../core/desktop/fakes.dart';
import '../helpers/app_paths.dart';
import '../helpers/site_rules.dart';
import '../helpers/test_profiles.dart';

class _PhoneCore extends Mock implements CoreHandlerInterface {}

class _SetupAction extends SetupAction {
  @override
  Future<AuthorizeCode> authorizeCore() async => AuthorizeCode.error;

  @override
  Duration get minApplyDebounce => Duration.zero;
}

class _SystemProxy implements SystemProxy {
  final calls = <String>[];

  @override
  Future<bool> start(
    int port,
    List<String> bypassDomain,
    String? pacScript,
  ) async {
    calls.add('start $port');
    return true;
  }

  @override
  Future<SystemProxyHold> hold() async => SystemProxyHold.kept;

  @override
  Future<bool> stop() async {
    calls.add('stop');
    return true;
  }
}

const _id = 88;
const _good = SiteRule(id: 1, site: 'good.example', to: SiteRoute.block);

const _document = '''
proxies:
  - {name: Tokyo, type: ss, server: tokyo.example, port: 443}
  - {name: Seoul, type: ss, server: seoul.example, port: 443}
proxy-groups:
  - {name: Proxy, type: select, proxies: [Seoul, Tokyo]}
rules:
  - MATCH,Proxy
''';

const _own = SetupState(
  profileId: _id,
  profileLastUpdateDate: null,
  profileType: ProfileType.url,
  rules: [],
  proxyGroups: [],
  overrides: ProfileOverrides(),
);

/// A desktop Core that runs what it is given, but for a config it [refuses] to
/// check or one it [breaksOn], which leaves it on what it ran unless it [dies].
class _Desk {
  _Desk(this.home, {FakeConcordHelper? helper}) {
    final transport = FakeDesktopCoreTransport.connected()..onSend = null;
    service = ConcordService.test(
      DesktopCoreLifecycle(
        transport: transport,
        launcherResolver: MutableLauncherResolver(
          FakeLauncher(owner: CoreProcessOwner.direct, pid: 1),
        ),
      ),
      transport,
      guard: helper?.client,
    );
    addTearDown(service.close);
    transport.onSend = (message) => unawaited(_answer(transport, message));
  }

  final Directory home;
  late final ConcordService service;
  final methods = <String>[];
  var refuses = <String>{};
  var breaksOn = <String>{};
  var dies = false;
  var isRunning = false;
  String running = '';

  /// What goes on once the Core was asked for something.
  Future<void> Function(String method)? onCall;

  int count(String method) => methods.where((name) => name == method).length;

  Future<void> _answer(FakeDesktopCoreTransport transport, String raw) async {
    final request = jsonDecode(raw) as ConcordJson;
    final id = request['id'];
    if (id == null) return;
    final method = request['method']! as String;
    methods.add(method);
    await onCall?.call(method);
    final breaks = method == 'config.apply' && !_takes(_config);
    transport.addJson({
      'jsonrpc': '2.0',
      'id': id,
      if (breaks)
        'error': {
          'code': -32000,
          'message': 'broken',
          'data': {
            'kind': 'rejected',
            'issues': [
              {'code': 'invalid_value', 'message': 'broken'},
            ],
          },
        }
      else
        'result':
            _resultOf(method, request['params']) ?? {'sub': 100 + (id as int)},
    });
  }

  String get _config =>
      File(p.join(home.path, 'config.yaml')).readAsStringSync();

  bool _takes(String config) {
    final takes = !breaksOn.any(config.contains);
    if (!takes && dies) isRunning = false;
    return takes;
  }

  ConcordJson? _resultOf(String method, Object? params) {
    switch (method) {
      case 'core.hello':
        return {
          'protocol': 1,
          'methods': ['config.apply', 'engine.state'],
          'limits': {'maxMessage': 1 << 20},
        };
      case 'core.capabilities':
        return {
          'features': {'tun': true},
          'proxyTypes': ['ss'],
          'ruleTypes': ['MATCH'],
        };
      case 'config.validate':
        final profile = (params! as ConcordJson)['profile']! as ConcordJson;
        final config = File(profile['path']! as String).readAsStringSync();
        return {
          'issues': [
            if (refuses.any(config.contains)) {'message': 'refused'},
          ],
        };
      case 'validate.proxies':
        return {'issues': <Object?>[]};
      case 'config.apply':
        running = _config;
        return {'warnings': <Object?>[]};
      case 'config.general':
        return {'mixedPort': 7890, 'fellBack': false};
      case 'engine.start':
        isRunning = true;
      case 'engine.stop':
        isRunning = false;
      case 'engine.state':
        return {
          'sub': 1,
          'snapshot': {'state': isRunning ? 'running' : 'configured'},
        };
      case 'profile.inspect':
        return {
          'config': <String, Object?>{},
          'digest': 'd',
          'matchRules': ['MATCH,Proxy'],
          'proxies': 2,
          'proxyGroups': 1,
          'rules': 1,
        };
      case 'profile.preview':
        return {'document': _document};
    }
    return method.endsWith('.watch') ? null : {};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late MemorySiteRules kept;
  late _SystemProxy proxy;
  late ProviderContainer container;

  setUpAll(() {
    registerFallbackValue(
      const SetupParams(
        selectedMap: {},
        options: CoreOptions(testUrl: ''),
      ),
    );
    registerFallbackValue((List<TrackerInfo> _) => <String>[]);
  });

  setUp(() async {
    home = await Directory.systemTemp.createTemp('myntra-applying-');
    addTearDown(() => home.delete(recursive: true));
    await useAppPaths(home, protectHome: (_) async {});
    loadAppLocalizations(const Locale('en'));
    globalState
      ..lastConfigMd5 = null
      ..packageInfo = PackageInfo(
        appName: 'Myntra',
        packageName: 'app',
        version: '1.0.0',
        buildNumber: '1',
      );
    addTearDown(() {
      globalState
        ..lastConfigMd5 = null
        ..lastConfigCounts = null;
    });
    kept = MemorySiteRules(const SiteRules(rules: [_good]));
    proxy = _SystemProxy();
  });

  SiteRulesAction action() => container.read(siteRulesActionProvider.notifier);
  SetupAction setup() => container.read(setupActionProvider.notifier);
  SiteRules rules() => container.read(siteRuleListProvider).rules;
  SiteRulesPhase phase() => container.read(siteRulesApplyingProvider);
  bool isStart() => container.read(isStartProvider);

  void block(String site) =>
      action().change((list) => list.add(site, SiteRoute.block), told: site);

  Future<void> settled() async {
    await action().applied;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  Future<void> open(
    CoreHandlerInterface core, {
    bool authorized = false,
  }) async {
    container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        siteRuleKeeperProvider.overrideWithValue(kept),
        currentProfileIdProvider.overrideWithBuild((_, _) => _id),
        profilesProvider.overrideWith(
          () => TestProfiles([
            const Profile(
              id: _id,
              type: ProfileType.file,
              autoUpdateDuration: Duration.zero,
            ),
            const Profile(
              id: _id + 1,
              type: ProfileType.file,
              autoUpdateDuration: Duration.zero,
            ),
          ]),
        ),
        setupStateProvider.overrideWith(
          (_, id) => _own.copyWith(profileId: id),
        ),
        setupActionProvider.overrideWith(_SetupAction.new),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.listen(currentProfileIdProvider, (_, _) {});
    container.read(initProvider.notifier).value = true;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    container.read(networkSettingProvider.notifier).value = const NetworkProps(
      systemProxy: true,
    );
    if (authorized) {
      container.read(authorizedTunEnableProvider.notifier).value =
          TunAuthorizationState.authorized;
    }
    await container.read(siteRuleListProvider.notifier).load();
    final queue = SystemProxyQueue(proxy);
    container.listen(
      proxyStateProvider,
      (_, state) => unawaited(queue.apply(state)),
      fireImmediately: true,
    );
  }

  Future<_Desk> connect({FakeConcordHelper? helper}) async {
    final desk = _Desk(home, helper: helper);
    await open(desk.service, authorized: helper != null);
    await desk.service.initialize(home.path);
    expect(await setup().setRunning(true), isTrue);
    await settled();
    expect(isStart(), isTrue);
    expect(desk.running, contains('good.example'));
    desk.methods.clear();
    proxy.calls.clear();
    return desk;
  }

  group('a computer without protection', () {
    test('goes by a new rule at once', () async {
      final desk = await connect();
      block('new.example');
      expect(rules().rules.map((rule) => rule.site), [
        'good.example',
        'new.example',
      ]);
      await action().applied;
      expect(desk.running, contains('DOMAIN-SUFFIX,new.example'));
      await settled();
      expect(desk.count('config.apply'), 1);
      expect(kept.rules, rules());
      expect(isStart(), isTrue);
      expect(phase(), SiteRulesPhase.none);
      expect(proxy.calls, isEmpty);
    });

    test('takes what is done in one go as one', () async {
      final desk = await connect();
      for (final site in ['a.example', 'b.example', 'c.example']) {
        block(site);
      }
      await settled();
      expect(desk.count('config.apply'), 1);
      expect(desk.running, contains('c.example'));
    });

    test('applies only the last of what comes while it checks', () async {
      final desk = await connect();
      final asked = Completer<void>();
      final goesOn = Completer<void>();
      desk.onCall = (method) async {
        if (method != 'config.validate' || asked.isCompleted) return;
        asked.complete();
        await goesOn.future;
      };
      block('a.example');
      await asked.future;
      block('b.example');
      block('c.example');
      goesOn.complete();
      await settled();
      expect(desk.count('config.apply'), 1);
      expect(desk.running, contains('c.example'));
    });

    test('is left alone by a rule the Core would refuse', () async {
      final desk = await connect();
      final before = desk.running;
      desk.refuses = {'bad.example'};
      block('bad.example');
      await settled();
      expect(rules().rules, [_good]);
      expect(kept.rules.rules, [_good]);
      expect(desk.methods, isNot(contains('config.apply')));
      expect(desk.methods, isNot(contains('engine.stop')));
      expect(desk.running, before);
      expect(File(p.join(home.path, 'config.yaml')).readAsStringSync(), before);
      expect(isStart(), isTrue);
      expect(proxy.calls, isEmpty);
    });

    for (final dies in [false, true]) {
      test('keeps the system proxy while a failed rule is taken back'
          '${dies ? ' from a Core that died of it' : ''}', () async {
        final desk = await connect();
        desk
          ..breaksOn = {'bad.example'}
          ..dies = dies;
        final phases = <SiteRulesPhase>[];
        final runs = <bool>[];
        container.listen(
          siteRulesApplyingProvider,
          (_, phase) => phases.add(phase),
        );
        container.listen(isStartProvider, (_, isStart) => runs.add(isStart));
        block('bad.example');
        await settled();
        expect(runs, isEmpty);
        expect(desk.methods.contains('engine.stop'), dies);
        expect(phases, [SiteRulesPhase.trying, SiteRulesPhase.none]);
        expect(proxy.calls, isEmpty);
        expect(rules().rules, [_good]);
        expect(kept.rules.rules, [_good]);
        expect(desk.running, contains('good.example'));
        expect(desk.isRunning, isTrue);
        expect(isStart(), isTrue);

        block('fine.example');
        await settled();
        expect(desk.running, contains('fine.example'));
      });
    }

    group('that cannot be brought back', () {
      late _Desk desk;

      setUp(() async {
        desk = await connect();
        desk
          ..breaksOn = {'proxies'}
          ..dies = true;
        block('bad.example');
        await settled();
      });

      test('keeps the system proxy on the dead port', () async {
        expect(phase(), SiteRulesPhase.none);
        expect(
          container.read(runRecoveryProvider).phase,
          RecoveryPhase.reconnecting,
        );
        expect(rules().rules, [_good]);
        expect(proxy.calls, isEmpty);
        expect(container.read(proxyStateProvider).held, isTrue);
      });

      test('lets go of it once the user disconnects', () async {
        await setup().setRunning(false);
        await settled();
        expect(container.read(runRecoveryProvider).phase, RecoveryPhase.none);
        expect(proxy.calls, ['stop']);
      });
    });

    test('stays off when the user disconnects halfway', () async {
      final desk = await connect();
      desk.breaksOn = {'bad.example'};
      Future<void>? stopping;
      desk.onCall = (method) async {
        if (method == 'config.apply') {
          stopping ??= setup().setRunning(false);
        }
      };
      block('bad.example');
      await settled();
      await stopping;
      expect(isStart(), isFalse);
      expect(desk.isRunning, isFalse);
      expect(desk.count('config.apply'), 1);
      expect(phase(), SiteRulesPhase.none);
      expect(proxy.calls, ['stop']);
    });

    test('leaves it to the next profile once another is picked', () async {
      final desk = await connect();
      desk.onCall = (method) async {
        if (method == 'config.validate') {
          container.read(currentProfileIdProvider.notifier).value = _id + 1;
        }
      };
      block('new.example');
      await settled();
      expect(desk.count('config.apply'), 0);
      expect(rules().rules, hasLength(2));
      expect(isStart(), isTrue);
    });

    test('that is off is left alone', () async {
      final desk = _Desk(home);
      await open(desk.service);
      await desk.service.initialize(home.path);
      desk.methods.clear();
      block('new.example');
      await settled();
      expect(rules().rules, hasLength(2));
      expect(desk.methods, isNot(contains('config.apply')));
      expect(phase(), SiteRulesPhase.none);
    });
  });

  test('a protected computer holds its block while a rule fails', () async {
    final helper = FakeConcordHelper();
    final desk = await connect(helper: helper);
    final states = <String>{};
    desk.breaksOn = {'bad.example'};
    desk.onCall = (_) async => states.add(helper.state);
    block('bad.example');
    await settled();
    expect(states, isNot(contains('off')));
    expect(helper.requests, isNot(contains('open')));
    expect(rules().rules, [_good]);
    expect(desk.isRunning, isTrue);
    expect(isStart(), isTrue);
  });

  test('a profile whose script is gone is let go by its own rules', () async {
    kept = MemorySiteRules(const SiteRules(scripts: [HeldScript(_id)]));
    final desk = _Desk(home);
    await open(desk.service);
    await desk.service.initialize(home.path);
    await setup().setRunning(true);
    await settled();
    desk.breaksOn = {'nothing'};
    action().release(_id);
    await settled();
    expect(rules().scripts, const [HeldScript(_id, released: true)]);

    desk.refuses = {'proxies'};
    action().release(_id);
    await settled();
    expect(rules().scripts, const [HeldScript(_id, released: true)]);
  });

  group('a phone', () {
    late _PhoneCore core;
    late List<String> given;
    late Set<String> breaksOn;
    late List<TrackerInfo> connections;

    TrackerInfo connection(String host, {String ip = '', DateTime? start}) =>
        TrackerInfo(
          id: '$host$ip',
          start: start ?? DateTime(2027),
          metadata: Metadata(host: host, destinationIP: ip, network: 'tcp'),
          chains: const ['Tokyo'],
          rule: 'Match',
          rulePayload: '',
        );

    setUp(() {
      given = [];
      breaksOn = {};
      connections = [];
      core = _PhoneCore();
      when(() => core.getProfileBase(any())).thenAnswer(
        (_) async => const ProfileBase(
          config: {},
          digest: 'd',
          matchRules: ['MATCH,Proxy'],
          rules: 1,
        ),
      );
      when(() => core.getProfileOutbounds(any())).thenAnswer(
        (_) async => profileOutboundsOf(
          loadPlainYaml(_document)! as Map<String, dynamic>,
        ),
      );
      when(() => core.setupConfig(any())).thenAnswer((invocation) async {
        final params = invocation.positionalArguments.single as SetupParams;
        final sites = jsonEncode(sitesIn(params.base!.overlay));
        if (breaksOn.any(sites.contains)) {
          throw const CoreMethodException(
            code: 'config_rejected',
            message: 'refused',
          );
        }
        given.add(sites);
      });
      when(() => core.getExternalProviders()).thenAnswer((_) async => []);
      when(
        () => core.getProxies(),
      ).thenAnswer((_) async => const ProxiesData(all: [], proxies: {}));
      when(() => core.getConnectionsWith<List<String>>(any())).thenAnswer(
        (invocation) async =>
            (invocation.positionalArguments.single
                as List<String> Function(List<TrackerInfo>))(connections),
      );
      when(() => core.closeConnection(any())).thenAnswer((_) async {});
      when(() => core.startListener()).thenAnswer((_) async {});
    });

    Future<void> run() async {
      await open(core);
      container.read(runTimeProvider.notifier).value = 1;
      await setup().applyProfile();
      given.clear();
    }

    test('that is off is told too, as it starts on what it has', () async {
      await open(core);
      await setup().applyProfile();
      given.clear();
      block('new.example');
      await settled();
      expect(given.single, contains('new.example'));
      verifyNever(() => core.getConnectionsWith<List<String>>(any()));
    });

    test('makes the connections of a changed site anew', () async {
      await run();
      connections = [
        connection('new.example'),
        connection('www.new.example'),
        connection('new.example.org'),
        connection('good.example'),
        connection('', ip: '203.0.113.9'),
        connection('late.new.example', start: DateTime(2100)),
      ];
      block('new.example');
      await settled();
      expect(given.single, contains('new.example'));
      expect(verify(() => core.closeConnection(captureAny())).captured, [
        'new.example',
        'www.new.example',
      ]);

      action().change(
        (list) => list.add('203.0.113.0/24', SiteRoute.home),
        told: '',
      );
      await settled();
      expect(verify(() => core.closeConnection(captureAny())).captured, [
        '203.0.113.9',
      ]);
    });

    test('goes back to the last rules that worked', () async {
      await run();
      breaksOn = {'bad.example'};
      block('bad.example');
      await settled();
      expect(rules().rules, [_good]);
      expect(given.single, contains('good.example'));
      expect(isStart(), isTrue);
      expect(phase(), SiteRulesPhase.none);
      verifyNever(() => core.closeConnection(any()));
    });

    test('forgets the way a rule went before it was changed', () async {
      await run();
      container.listen(siteRuleHitsProvider, (_, _) {});
      final hits = container.read(siteRuleHitsProvider);
      final states = container.read(siteRuleStatesProvider);
      expect(states, contains(1));
      action().change((list) => list.choose(1, SiteRoute.home), told: '');
      expect(container.read(siteRuleStatesProvider), isNot(contains(1)));
      hits.add(connection('good.example'));
      expect(hits[1]?.count, 1);
      await settled();
      expect(hits[1], isNull);
      expect(container.read(siteRuleStatesProvider), contains(1));
    });

    test('takes the last change back', () async {
      await run();
      late final SiteRulesChange made;
      action().change(
        (list) => made = list.add('new.example', SiteRoute.home),
        told: '',
      );
      await settled();
      action().undo(made);
      expect(rules().rules, [_good]);
      await settled();
      expect(given, hasLength(2));
      expect(given.last, isNot(contains('new.example')));
    });

    test('knows a deleted profile again by the names of its servers', () async {
      const gone = _id + 1;
      kept = MemorySiteRules(
        const SiteRules(
          rules: [
            SiteRule(
              id: 1,
              site: 'a.example',
              to: SiteRoute.server,
              target: SiteTarget('Tokyo', profile: gone),
            ),
            SiteRule(
              id: 2,
              site: 'b.example',
              to: SiteRoute.block,
              scope: SiteScope.only({gone}),
            ),
          ],
        ),
      );
      await open(core);
      await container.read(profilesActionProvider.notifier).deleteProfile(gone);
      expect(kept.rules.encode(), isNot(contains('$gone')));
      expect(rules().rules.single.target, const SiteTarget('Tokyo'));
      await setup().applyProfile();
      expect(
        container.read(siteRuleStatesProvider)[1]!.status,
        SiteRuleStatus.active,
      );
      expect(rules().rules.single.target!.profile, _id);
    });
  });
}

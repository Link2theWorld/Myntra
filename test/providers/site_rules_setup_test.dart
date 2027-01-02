import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/common/yaml.dart';
import 'package:fl_clash/core/concord/inner_groups.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/concord_service.dart';
import 'package:fl_clash/core/desktop/concord_session_rpc.dart';
import 'package:fl_clash/core/desktop/lifecycle.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/interface.dart';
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

/// The real setup, which asks nobody for an administrator.
class _SetupAction extends SetupAction {
  @override
  Future<AuthorizeCode> authorizeCore() async => AuthorizeCode.error;

  @override
  Duration get minApplyDebounce => Duration.zero;
}

const _id = 88;
const _tokyo = 'DOMAIN-SUFFIX,a.example';

const _rules = [
  SiteRule(
    id: 1,
    site: 'a.example',
    to: SiteRoute.server,
    target: SiteTarget('Tokyo'),
  ),
  SiteRule(id: 2, site: 'ads.example', to: SiteRoute.block),
  SiteRule(id: 3, site: 'www.bank.example', exact: true, to: SiteRoute.direct),
];

const _document = '''
proxies:
  - {name: Tokyo, type: ss, server: tokyo.example, port: 443}
  - {name: Seoul, type: ss, server: seoul.example, port: 443}
proxy-groups:
  - {name: Proxy, type: select, proxies: [Seoul, Tokyo]}
rules:
  - DOMAIN,home.example,DIRECT
  - MATCH,DIRECT
''';

const _own = SetupState(
  profileId: _id,
  profileLastUpdateDate: null,
  profileType: ProfileType.url,
  rules: [],
  proxyGroups: [],
  overrides: ProfileOverrides(),
);

final _custom = _own.copyWith(
  profileType: ProfileType.custom,
  appProxies: const [
    CustomProxy(
      id: 1,
      definition: {
        'name': 'Tokyo',
        'type': 'ss',
        'server': 'tokyo.example',
        'port': 443,
      },
    ),
  ],
  proxyGroups: const [
    ProxyGroup(
      id: 1,
      name: 'Proxy',
      type: GroupType.Selector,
      proxies: ['DIRECT', 'Tokyo'],
    ),
  ],
  rules: [Rule.parse('MATCH,Proxy', id: 1)],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late Map<String, ConcordJson> results;
  late MemorySiteRules kept;

  setUpAll(() {
    registerFallbackValue(
      const SetupParams(
        selectedMap: {},
        options: CoreOptions(testUrl: ''),
      ),
    );
  });

  setUp(() async {
    home = await Directory.systemTemp.createTemp('myntra-sites-');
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
    kept = MemorySiteRules(const SiteRules(rules: _rules));
    results = {
      'core.hello': {
        'protocol': 1,
        'methods': ['config.apply', 'engine.state'],
        'limits': {'maxMessage': 1 << 20},
      },
      'core.capabilities': {
        'features': {'tun': true},
        'proxyTypes': ['ss'],
        'ruleTypes': ['MATCH'],
      },
      'config.general': {'mixedPort': 7890, 'fellBack': false},
      'config.validate': {'issues': <Object?>[]},
      'config.apply': {'warnings': <Object?>[]},
      'engine.state': {
        'sub': 1,
        'snapshot': {'state': 'configured'},
      },
      'profile.inspect': {
        'config': <String, Object?>{},
        'digest': 'd',
        'matchRules': ['MATCH,DIRECT'],
        'proxies': 2,
        'proxyGroups': 1,
        'rules': 2,
      },
      'profile.preview': {'document': _document},
    };
  });

  ConcordService desktopCore({required bool guarded}) {
    final transport = FakeDesktopCoreTransport.connected();
    final service = ConcordService.test(
      DesktopCoreLifecycle(
        transport: transport,
        launcherResolver: MutableLauncherResolver(
          FakeLauncher(owner: CoreProcessOwner.direct, pid: 1),
        ),
      ),
      transport,
      guard: guarded ? FakeConcordHelper().client : null,
    );
    addTearDown(service.close);
    transport.onSend = (message) {
      final request = jsonDecode(message) as ConcordJson;
      final id = request['id'];
      if (id == null) return;
      final method = request['method']! as String;
      // A profile filled in by hand is read from the file it was written to.
      if (method == 'profile.preview') {
        final source = ((request['params'] as Map)['compose'] as Map)['source'];
        final file = File('${(source as Map)['path']}');
        if (file.existsSync()) {
          results[method] = {'document': file.readAsStringSync()};
        }
      }
      transport.addJson({
        'jsonrpc': '2.0',
        'id': id,
        'result':
            results[method] ??
            (method.endsWith('.watch')
                ? {'sub': 100 + (id as int)}
                : <String, Object?>{}),
      });
    };
    return service;
  }

  _PhoneCore phoneCore([Map<String, Object?> config = const {}]) {
    final core = _PhoneCore();
    when(() => core.getProfileBase(any())).thenAnswer(
      (_) async => ProfileBase(
        config: {...config},
        digest: 'd',
        matchRules: const ['MATCH,Proxy'],
        rules: 2,
      ),
    );
    when(() => core.getProfileOutbounds(any())).thenAnswer(
      (_) async =>
          profileOutboundsOf(loadPlainYaml(_document)! as Map<String, dynamic>),
    );
    when(() => core.setupConfig(any())).thenAnswer((_) async {});
    when(() => core.getExternalProviders()).thenAnswer((_) async => []);
    when(
      () => core.getProxies(),
    ).thenAnswer((_) async => const ProxiesData(all: [], proxies: {}));
    return core;
  }

  Future<ProviderContainer> open(
    CoreHandlerInterface core, {
    SetupState state = _own,
    Mode mode = Mode.rule,
    bool authorized = true,
    int? scriptId,
  }) async {
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        siteRuleKeeperProvider.overrideWithValue(kept),
        currentProfileIdProvider.overrideWithBuild((_, _) => _id),
        profilesProvider.overrideWith(
          () => TestProfiles([
            Profile(
              id: _id,
              type: state.profileType,
              autoUpdateDuration: Duration.zero,
              scriptId: scriptId,
            ),
          ]),
        ),
        setupStateProvider.overrideWith((_, _) => state),
        setupActionProvider.overrideWith(_SetupAction.new),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(patchClashConfigProvider.notifier).value = PatchClashConfig(
      mode: mode,
    );
    if (authorized) {
      container.read(authorizedTunEnableProvider.notifier).value =
          TunAuthorizationState.authorized;
    }
    await container.read(siteRuleListProvider.notifier).load();
    return container;
  }

  Future<BuiltProfile> build(
    ProviderContainer container, [
    SetupState state = _own,
  ]) => container
      .read(setupActionProvider.notifier)
      .getProfile(
        setupState: state,
        patchConfig: container.read(patchClashConfigProvider),
      );

  /// What the Core is given to run.
  Future<List<String>> runs(ConcordService service, BuiltProfile built) async {
    await service.initialize(home.path);
    await service.setupConfig(
      SetupParams(
        base: built.base,
        selectedMap: const {},
        options: const CoreOptions(testUrl: 'https://example.test'),
      ),
    );
    final written = File(p.join(home.path, 'config.yaml')).readAsStringSync();
    return ((loadPlainYaml(written)! as Map)['rules'] as List).cast();
  }

  final tokyo = concordSiteGroup(SiteGroupKind.server, 'Tokyo');

  for (final (name, state) in [
    ('a subscription', _own),
    ('own servers', _custom),
  ]) {
    for (final mode in [Mode.global, Mode.rule]) {
      for (final guarded in [true, false]) {
        final run =
            '$name in ${mode.name} mode, ${guarded ? 'guarded' : 'open'}';
        test('a computer runs the rules with $run', () async {
          final service = desktopCore(guarded: guarded);
          final container = await open(
            service,
            state: state,
            mode: mode,
            authorized: guarded,
          );
          final rules = await runs(service, await build(container, state));
          final refusal = guarded ? concordRefusalGroup : 'REJECT';
          expect(
            rules.map(withoutBrowsers),
            containsAllInOrder([
              startsWith('AND,((DOMAIN,www.bank.example),(NETWORK,TCP),'),
              startsWith('AND,((DOMAIN,www.bank.example),(NETWORK,UDP),'),
              'DOMAIN-SUFFIX,ads.example,$refusal',
              '$_tokyo,$tokyo',
              '$_tokyo,$refusal',
            ]),
          );
        });
      }
    }

    test('a phone is told the rules with $name', () async {
      final container = await open(phoneCore(), state: state);
      final built = await build(container, state);
      expect(sitesIn(built.yaml), built.sites!.plan.toJson());
      expect(built.yaml, built.base?.overlay ?? built.yaml);
      expect(built.sites!.plan.groups.single.name, 'Tokyo');
      const bank = '(DOMAIN,www.bank.example)';
      expect(built.sites!.plan.site.map((line) => line.head), [
        'PROCESS-NAME-WILDCARD,claude*',
        'PROCESS-NAME-WILDCARD,com.anthropic.*',
        'AND,($bank,(NETWORK,TCP),(OR,((DST-PORT,80),(DST-PORT,443))))',
        'AND,($bank,(NETWORK,UDP),(DST-PORT,443))',
        'DOMAIN-SUFFIX,ads.example',
        _tokyo,
        _tokyo,
      ]);
      expect(built.counts.rules, (state == _own ? 2 : 1) + 7);
    });
  }

  test('nothing is read or added where there are no rules', () async {
    kept = MemorySiteRules();
    final phone = phoneCore();
    final built = await build(await open(phone));
    verifyNever(() => phone.getProfileOutbounds(any()));
    expect(built.yaml, isNot(startsWith('#')));
    expect(built.counts.rules, 2);

    final desktop = await build(await open(desktopCore(guarded: true)));
    expect(desktop.base!.toJson(), isNot(contains('sites')));
    expect(desktop.counts.rules, 2);
  });

  test('without a profile there is no rule to go out by', () async {
    for (final core in [phoneCore(), desktopCore(guarded: true)]) {
      final built = await build(
        await open(core),
        _own.copyWith(profileId: null),
      );
      expect(built.sites, isNull);
      expect(built.yaml, isNot(contains('example')));
    }
  });

  test('the config shown to somebody opens with no comment', () async {
    final container = await open(phoneCore(), state: _custom);
    final shown = await container
        .read(setupActionProvider.notifier)
        .getProfileWithId(_id);
    expect(shown, isNot(contains('myntra-sites')));
    expect((loadPlainYaml(shown)! as Map)['rules'], ['MATCH,Proxy']);
  });

  test('a changed rule is a changed config', () async {
    for (final core in [phoneCore(), desktopCore(guarded: true)]) {
      kept = MemorySiteRules(const SiteRules(rules: _rules));
      final container = await open(core);
      final setup = container.read(setupActionProvider.notifier);
      final list = container.read(siteRuleListProvider.notifier);
      if (core is ConcordService) await core.initialize(home.path);
      globalState.lastConfigMd5 = null;

      expect(await setup.applyProfile(), isTrue);
      final first = globalState.lastConfigMd5;
      expect(await setup.inputsApplied(), isTrue);
      expect(
        container.read(siteRuleListProvider).rules.rules.first.target,
        const SiteTarget('Tokyo', profile: _id, print: 'ss|tokyo.example|443'),
      );
      expect(
        container.read(siteRuleStatesProvider)[1]?.status,
        SiteRuleStatus.active,
      );

      list.choose(2, SiteRoute.home);
      expect(await setup.inputsApplied(), isFalse);
      expect(await setup.applyProfile(), isTrue);
      expect(globalState.lastConfigMd5, isNot(first));
      expect(await setup.inputsApplied(), isTrue);

      list.choose(2, SiteRoute.block);
      await setup.applyProfile();
      expect(globalState.lastConfigMd5, first);
    }
  });

  group('a profile whose script is gone', () {
    Future<String> yaml({
      bool guarded = false,
      Mode mode = Mode.rule,
      int? scriptId,
      List<HeldScript> scripts = const [],
      SetupState state = _own,
    }) async {
      kept = MemorySiteRules(SiteRules(scripts: scripts));
      final service = desktopCore(guarded: guarded);
      final container = await open(
        service,
        state: state,
        mode: mode,
        authorized: guarded,
        scriptId: scriptId,
      );
      final built = await build(container, state);
      return '${built.yaml}${await runs(service, built)}';
    }

    test('goes by Home until somebody lets it go by its own rules', () async {
      final global = await yaml(mode: Mode.global);
      final own = await yaml();
      expect(own, contains('MATCH,DIRECT'));
      expect(global, isNot(contains('DIRECT')));

      expect(await yaml(scripts: const [HeldScript(_id)]), global);
      expect(await yaml(scriptId: 5), global);
      expect(
        await yaml(
          scriptId: 5,
          scripts: const [HeldScript(_id, released: true)],
        ),
        own,
      );
      expect(await yaml(scripts: const [HeldScript(_id + 1)]), own);
    });

    test('needs no holding where nothing leaves directly anyway', () async {
      expect(
        await yaml(guarded: true, scripts: const [HeldScript(_id)]),
        await yaml(guarded: true),
      );
      expect(
        await yaml(state: _custom, scriptId: 5),
        await yaml(state: _custom),
      );
    });
  });

  test('a rule waits for a server of a nested subscription', () async {
    const site = SiteRule(
      id: 1,
      site: 'a.example',
      to: SiteRoute.server,
      target: SiteTarget('Osaka'),
    );
    kept = MemorySiteRules(const SiteRules(rules: [site]));
    final core = phoneCore({
      'proxy-providers': {
        'nested': {'type': 'http', 'url': 'https://example.test/'},
      },
    });
    final container = await open(core);
    final setup = container.read(setupActionProvider.notifier);
    SiteTarget? target() =>
        container.read(siteRuleListProvider).rules.rules.single.target;
    void show(String type) {
      container.read(groupsProvider.notifier).value = [
        Group(
          name: 'Myntra',
          type: GroupType.Selector,
          all: [Proxy(name: 'Osaka', type: type)],
        ),
      ];
    }

    show('Shadowsocks');
    expect(target(), site.target);
    await setup.applyProfile();
    expect(container.read(siteRuleStatesProvider)[1]!.waiting, isTrue);
    show('Direct');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(target(), site.target);
    verify(() => core.setupConfig(any())).called(1);

    final again = Completer<SetupParams>();
    when(() => core.setupConfig(any())).thenAnswer((invocation) async {
      again.complete(invocation.positionalArguments.single as SetupParams);
    });
    show('Shadowsocks');
    expect(target(), const SiteTarget('Osaka', profile: _id));
    final overlay = (await again.future).base!.overlay;
    expect((sitesIn(overlay)! as Map)['groups'], [
      {'id': 'g1', 'of': 'nested', 'name': 'Osaka', 'filter': r'^Osaka$'},
    ]);
    expect(container.read(siteRuleStatesProvider)[1]!.waiting, isFalse);
  });
}

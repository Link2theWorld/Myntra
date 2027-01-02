import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/yaml.dart';
import 'package:fl_clash/core/concord/inner_groups.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/concord_network.dart';
import 'package:fl_clash/core/desktop/concord_service.dart';
import 'package:fl_clash/core/desktop/concord_session_rpc.dart';
import 'package:fl_clash/core/desktop/lifecycle.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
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
import '../helpers/default_fixtures.dart';
import '../helpers/test_profiles.dart';

class _MobileCore extends Mock implements CoreHandlerInterface {}

/// The same path on every machine, as the fingerprint covers it.
class _Home extends Fake implements Directory {
  @override
  String get path => '/myntra';

  @override
  Future<Directory> create({bool recursive = false}) async => this;
}

const _modes = [Mode.global, Mode.rule];
const _profileId = 1;
const _bulk = {'proxies', 'proxy-groups', 'rules', 'sub-rules'};
const _geodata = (
  cnDomainPath: '/myntra/geodata/cn_domain.mrs',
  cnIpPath: '/myntra/geodata/cn_ip.mrs',
);

Map<String, dynamic> _profileOf(String name) =>
    loadPlainYaml(readDefaultProfile(name))! as Map<String, dynamic>;

List<String> _rulesOf(Map<String, dynamic> config) =>
    (config['rules'] as List? ?? const []).cast<String>();

ProfileBase _baseOf(String name) {
  final profile = _profileOf(name);
  final rules = _rulesOf(profile);
  int count(String key) => (profile[key] as List? ?? const []).length;
  return ProfileBase(
    config: {
      for (final MapEntry(:key, :value) in profile.entries)
        if (!_bulk.contains(key)) key: value,
    },
    digest: 'digest of $name',
    matchRules: [...rules.where((rule) => rule.startsWith('MATCH,'))],
    proxies: count('proxies'),
    proxyGroups: count('proxy-groups'),
    rules: rules.length,
  );
}

ProviderContainer _install(CoreHandlerInterface core) {
  final container = ProviderContainer(
    overrides: [
      ...buildConfigOverrides(Config.realFromJson(null)),
      profilesProvider.overrideWith(
        () => TestProfiles(const [
          Profile(
            id: _profileId,
            type: ProfileType.url,
            label: 'default',
            url: 'https://airport.example/subscription',
            autoUpdateDuration: Duration(days: 1),
          ),
        ]),
      ),
      coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

Future<BuiltProfile> _build(ProviderContainer container, Mode mode) async =>
    container
        .read(setupActionProvider.notifier)
        .getProfile(
          setupState: await container.read(
            setupStateProvider(_profileId).future,
          ),
          patchConfig: container
              .read(patchClashConfigProvider)
              .copyWith(mode: mode),
        );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await useAppPaths(_Home(), protectHome: (_) async {});
    loadAppLocalizations(const Locale('en'));
    final memory = db.Database(NativeDatabase.memory());
    db.database = memory;
    addTearDown(memory.close);
    globalState.packageInfo = PackageInfo(
      appName: 'Myntra',
      packageName: 'app',
      version: '1.0.0',
      buildNumber: '1',
    );
  });

  ConcordService desktopCore(String name, {required bool guarded}) {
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
    final base = _baseOf(name);
    final results = <String, ConcordJson>{
      'core.hello': {
        'protocol': 1,
        'methods': ['config.apply', 'engine.state'],
        'limits': {'maxMessage': 4096},
      },
      'core.capabilities': {
        'features': {'tun': true},
        'proxyTypes': <String>[],
        'ruleTypes': <String>[],
      },
      'config.general': {'mixedPort': 7890, 'fellBack': false},
      'config.validate': {'issues': <Object?>[]},
      'config.apply': {'warnings': <Object?>[]},
      'engine.state': {
        'sub': 1,
        'snapshot': {'state': 'configured'},
      },
      'profile.inspect': {
        'config': base.config,
        'digest': base.digest,
        'matchRules': base.matchRules,
        'proxies': base.proxies,
        'proxyGroups': base.proxyGroups,
        'rules': base.rules,
      },
      'profile.preview': {'document': readDefaultProfile(name)},
      'validate.proxies': {'issues': <Object?>[]},
    };
    transport.onSend = (message) {
      final request = jsonDecode(message) as ConcordJson;
      final id = request['id'];
      if (id == null) return;
      final method = request['method']! as String;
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

  Future<BuiltProfile> desktopProfile(
    ConcordService service,
    Mode mode, {
    required bool guarded,
  }) async {
    final container = _install(service);
    if (guarded) {
      container.read(authorizedTunEnableProvider.notifier).value =
          TunAuthorizationState.authorized;
    }
    return _build(container, mode);
  }

  Map<String, dynamic> route(
    String name,
    BuiltProfile built, {
    required bool guarded,
    ({String? cnDomainPath, String? cnIpPath}) geodata = _geodata,
  }) {
    final config = mergeConcordOverlay(
      _profileOf(name),
      loadPlainYaml(built.yaml)! as Map<String, dynamic>,
    );
    final rules = _rulesOf(config);
    return routeConcordProfile(
      {
        ...config,
        'rules': [
          ...rules,
          if (!rules.any((rule) => rule.startsWith('MATCH,'))) 'MATCH,REJECT',
        ],
      },
      guarded: guarded,
      lanRules: guarded
          ? buildLockdownLanRules(refusal: concordRefusalGroup)
          : const [],
      geodata: geodata,
    );
  }

  group('a default install on a desktop', () {
    for (final name in defaultProfiles) {
      for (final mode in _modes) {
        for (final guarded in [true, false]) {
          final id = '$name-${mode.name}-${guarded ? 'guarded' : 'open'}';

          test('builds $id as recorded', () async {
            final service = desktopCore(name, guarded: guarded);
            final built = await desktopProfile(service, mode, guarded: guarded);
            final routed = route(name, built, guarded: guarded);
            expectDefault('desktop/$id.yaml', encodeDefault(routed));
            if (guarded) {
              final locked = lockConcordNetwork(
                routed,
                device: 'utun64',
                strictRoute: false,
              );
              expectDefault('desktop/$id-locked.yaml', encodeDefault(locked));
            }
          });

          test('runs $id as it is built', () async {
            final home = await Directory.systemTemp.createTemp('defaults-');
            addTearDown(() => home.delete(recursive: true));
            final service = desktopCore(name, guarded: guarded);
            final built = await desktopProfile(service, mode, guarded: guarded);

            await service.initialize(home.path);
            await service.setupConfig(
              SetupParams(
                base: built.base,
                selectedMap: const {},
                options: const CoreOptions(testUrl: ''),
              ),
            );

            final written = File(
              p.join(home.path, 'config.yaml'),
            ).readAsStringSync();
            final routed = route(
              name,
              built,
              guarded: guarded,
              geodata: (cnDomainPath: null, cnIpPath: null),
            );
            final run = loadPlainYaml(written)! as Map<String, dynamic>;
            final tun = run['tun'] as Map;
            final expected = guarded
                ? lockConcordNetwork(
                    routed,
                    device: tun['device'] as String,
                    strictRoute: concordUsesStrictRoute(
                      isWindows: Platform.isWindows,
                      isLinux: Platform.isLinux,
                    ),
                    ipv6Address: Platform.isMacOS ? macOSTunIpv6 : null,
                  )
                : routed;
            expect(written, yaml.encode(expected));
          });
        }
      }
    }

    test('fingerprints every config as recorded', () async {
      final fingerprints = {
        for (final name in defaultProfiles)
          for (final mode in _modes)
            for (final guarded in [true, false])
              '$name-${mode.name}-${guarded ? 'guarded' : 'open'}':
                  (await desktopProfile(
                    desktopCore(name, guarded: guarded),
                    mode,
                    guarded: guarded,
                  )).md5,
      };
      expectDefault(
        'desktop/fingerprints.json',
        '${const JsonEncoder.withIndent('  ').convert(fingerprints)}\n',
      );
    });
  });

  group('a default install on a phone', () {
    for (final name in defaultProfiles) {
      for (final mode in _modes) {
        final id = '$name-${mode.name}';

        test('builds $id as recorded', () async {
          final core = _MobileCore();
          when(
            () => core.getProfileBase(any()),
          ).thenAnswer((_) async => _baseOf(name));

          final built = await _build(_install(core), mode);

          // A phone names itself, and only a Mac's own Core is told how to
          // take over its resolver.
          final overlay = built.yaml
              .replaceAll(
                RegExp(r'^ +dns-mode: "native"\n', multiLine: true),
                '',
              )
              .replaceAll(
                'Platform/${Platform.operatingSystem}',
                'Platform/PHONE',
              );
          expectDefault('mobile/$id.yaml', overlay);
        });
      }
    }
  });
}

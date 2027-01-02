import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/default_fixtures.dart';
import '../helpers/test_profiles.dart';

class _PhoneCore extends Mock implements CoreHandlerInterface {}

const _subscription = Profile(
  id: 1,
  type: ProfileType.url,
  label: '机场',
  url: 'https://airport.example/subscription',
  autoUpdateDuration: Duration(days: 1),
);

final _manual = Profile(
  id: 2,
  type: ProfileType.custom,
  label: 'By hand',
  autoUpdateDuration: const Duration(days: 1),
  overrides: ProfileOverrides(
    dns: defaultDns.copyWith(
      enable: true,
      nameserver: const ['https://dns.example/dns-query'],
      nameserverPolicy: const {'rule-set:work': 'system', '+.lan': '10.0.0.1'},
      fakeIpFilter: const ['+.printer.example'],
    ),
    dnsOverrideKeys: const {
      DnsOverrideKey.nameserver,
      DnsOverrideKey.nameserverPolicy,
      DnsOverrideKey.fakeIpFilter,
    },
    ntp: defaultNtp.copyWith(enable: true, server: 'time.example'),
    ntpOverrideKeys: const {NtpOverrideKey.enable, NtpOverrideKey.server},
    sniffer: defaultSniffer.copyWith(
      enable: true,
      skipDomain: const ['+.push.example'],
    ),
    snifferOverrideKeys: const {
      SnifferOverrideKey.enable,
      SnifferOverrideKey.skipDomain,
    },
    tun: defaultProfileTun.copyWith(
      mtu: 1400,
      routeExcludeAddress: const ['192.0.2.0/24'],
    ),
    tunOverrideKeys: const {
      TunOverrideKey.mtu,
      TunOverrideKey.routeExcludeAddress,
    },
    proxyProviders: const {
      '机场': ProxyProviderOptions(
        healthCheck: ProviderHealthCheck(interval: 600, lazy: true),
        proxyOverride: ProviderOverride(additionalPrefix: '机场 '),
        excludeFilter: 'expire',
      ),
    },
  ),
);

const _proxies = [
  CustomProxy(
    id: 11,
    definition: {
      'name': 'Home, LA',
      'type': 'vless',
      'server': '203.0.113.7',
      'port': 443,
      'uuid': '00000000-0000-4000-8000-000000000000',
      'tls': true,
      'reality-opts': {'public-key': 'key', 'short-id': '01'},
    },
  ),
  CustomProxy(
    id: 12,
    definition: {
      'name': 'Front',
      'type': 'socks5',
      'server': '203.0.113.8',
      'port': 1080,
    },
  ),
  CustomProxy(
    id: 13,
    definition: {'name': 'Not used', 'type': 'http', 'server': '203.0.113.9'},
  ),
];

const _groups = [
  ProxyGroup(
    id: 21,
    profileId: 2,
    name: 'Pick',
    type: GroupType.Selector,
    proxies: ['Home, LA', 'Nearest', 'DIRECT'],
    use: ['机场'],
    usePosition: {'机场': 1},
    icon: 'https://icons.example/pick.png',
  ),
  ProxyGroup(
    id: 22,
    profileId: 2,
    name: 'Nearest',
    type: GroupType.URLTest,
    use: ['机场'],
    filter: '(?i)tokyo`osaka',
    interval: 300,
    tolerance: 50,
    url: 'https://check.example/204',
    hidden: true,
  ),
  ProxyGroup(
    id: 23,
    profileId: 2,
    name: 'Everything',
    type: GroupType.Fallback,
    proxies: ['Front'],
    includeAllProxies: true,
    includeAllProviders: true,
    excludeType: 'direct',
  ),
];

const _ruleSets = [
  ClashProvider(
    id: 31,
    label: 'ads',
    url: 'https://rules.example/ads.yaml',
    behavior: RuleProviderBehavior.domain,
  ),
  ClashProvider(id: 32, label: 'work'),
  ClashProvider(id: 33, label: 'unused', url: 'https://rules.example/no.yaml'),
];

const _rules = [
  'RULE-SET,ads,REJECT',
  'AND,((RULE-SET,work),(NETWORK,UDP)),DIRECT',
  'DOMAIN-SUFFIX,bank.example,DIRECT',
  'IP-CIDR,198.51.100.0/24,Everything,no-resolve',
  'PROCESS-NAME,mail,Nearest',
  'GEOIP,CN,DIRECT',
  'MATCH,Pick',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('manual-');
    addTearDown(() => home.delete(recursive: true));
    await useAppPaths(home, protectHome: (_) async {});
    for (final path in [
      await appPath.getProfilePath('${_subscription.id}'),
      for (final provider in _ruleSets) await provider.corePath,
    ]) {
      await File(path).create(recursive: true);
    }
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
    await memory.restore(
      [_subscription, _manual],
      const [],
      [
        for (final (index, rule) in _rules.indexed)
          Rule.parse(
            rule,
            id: 41 + index,
          ).copyWith(profileId: 2, order: 'a$index'),
      ],
      const [],
      _groups,
      clashProviders: _ruleSets,
      customProxies: _proxies,
      proxyDialers: const [
        ProxyDialer(profileId: 2, proxyId: 11, target: 'Front'),
      ],
    );
  });

  for (final name in ['phone', 'desktop']) {
    for (final mode in [Mode.global, Mode.rule]) {
      test('a profile filled in by hand gets the same $name ${mode.name} '
          'config', () async {
        final core = name == 'phone'
            ? CoreController.scoped(_PhoneCore())
            : CoreController.concord('concord');
        final container = ProviderContainer(
          overrides: [
            ...buildConfigOverrides(Config.realFromJson(null)),
            profilesProvider.overrideWith(
              () => TestProfiles([_subscription, _manual]),
            ),
            coreHandlerProvider.overrideWithValue(core),
          ],
        );
        addTearDown(container.dispose);
        final built = await container
            .read(setupActionProvider.notifier)
            .getProfile(
              setupState: await container.read(
                setupStateProvider(_manual.id).future,
              ),
              patchConfig: container
                  .read(patchClashConfigProvider)
                  .copyWith(mode: mode),
            );
        expectDefault(
          'manual/$name-${mode.name}.yaml',
          built.yaml
              .replaceAll(
                RegExp(r'^ +dns-mode: "native"\n', multiLine: true),
                '',
              )
              .replaceAll('Platform/${Platform.operatingSystem}', 'Platform/X')
              .replaceAll(home.path, '/myntra'),
        );
      });
    }
  }
}

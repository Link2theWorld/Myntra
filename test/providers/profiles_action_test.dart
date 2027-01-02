import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/concord_links.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:yaml/yaml.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

class _RecordingSetupAction extends SetupAction {
  int applies = 0;

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) =>
      applies++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory home;
  late _MockCoreHandlerInterface core;
  late ProviderContainer container;

  setUpAll(() async {
    loadAppLocalizations(const Locale('en'));
    home = Directory.systemTemp.createTempSync('flclash-profiles-action-');
    await useAppPaths(home);
  });

  tearDownAll(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  setUp(() {
    core = _MockCoreHandlerInterface();
    when(() => core.validateConfig(any())).thenAnswer((_) async => null);
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(TestProfiles.new),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
  });

  void decodesTo(String link, List<Map<String, dynamic>> proxies) {
    when(
      () => core.decodeShareLinks([link]),
    ).thenAnswer((_) async => [proxies]);
  }

  Future<void> pumpHost(WidgetTester tester) async {
    const size = Size(1200, 1000);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container.read(viewSizeProvider.notifier).value = size;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: SizedBox()),
      ),
    );
  }

  Future<List<Map>> savedProxies(Profile profile) async {
    final config = loadYaml(await (await profile.file).readAsString()) as Map;
    return [for (final proxy in config['proxies'] as List) proxy as Map];
  }

  group('addProfileFromLink with a share link', () {
    test('saves a file profile named after the proxy it holds', () async {
      const link = 'vless://id@hk.example.com:443#HK';
      decodesTo(link, [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(profile.url, isEmpty);
      expect(profile.label, 'HK');
      expect(await savedProxies(profile), [
        {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
      ]);
      verify(() => core.validateConfig(any())).called(1);
    });

    test('names an unnamed proxy after its server', () async {
      const link = 'ss://YWVzLTEyOC1nY206cGFzcw@ss.example.com:8388';
      decodesTo(link, [
        {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link, label: 'Mine');

      final profile = container.read(profilesProvider).single;
      expect(profile.label, 'Mine');
      expect((await savedProxies(profile)).single['name'], 'ss.example.com');
    });

    test('moves a proxy off a name mihomo reserves', () async {
      const link = 'trojan://pass@t.example.com:443#DIRECT';
      decodesTo(link, [
        {'name': 'DIRECT', 'type': 'trojan', 'server': 't.example.com'},
      ]);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);

      final profile = container.read(profilesProvider).single;
      expect((await savedProxies(profile)).single['name'], 'DIRECT-01');
    });

    testWidgets('reports a link no proxy can be read from and adds nothing', (
      tester,
    ) async {
      const link = 'vmess://not-base64';
      decodesTo(link, const []);
      await pumpHost(tester);

      await container
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(link);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      expect(find.text(currentAppLocalizations.shareLinksInvalid), findsOne);
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.validateConfig(any()));
    });
  });

  group('addShareLinks', () {
    const naive = 'naive+https://u:p@a.example.com#A';
    const hy2 = 'hysteria2://p@a.example.com:443#A';

    test(
      'Concord appends only to a generated selector without losing YAML',
      () {
        final a = {'name': 'A', 'type': 'ss'};
        final b = {'name': 'B', 'type': 'ss'};
        final profile = concordLinkProfile([a]);
        expect(isConcordLinkProfile(profile), isTrue);
        expect(concordLinkProfile([a, b], profile), {
          'proxies': [a, b],
          'proxy-groups': [
            {
              'name': concordLinkGroup,
              'type': 'select',
              'proxies': ['A', 'B'],
            },
          ],
          'rules': ['MATCH,$concordLinkGroup'],
        });
        expect(
          isConcordLinkProfile({...profile, 'rule-providers': {}}),
          isFalse,
        );
        expect(
          isConcordLinkProfile({
            ...profile,
            'proxy-groups': [
              {
                'name': concordLinkGroup,
                'type': 'select',
                'proxies': ['DIRECT'],
              },
            ],
          }),
          isFalse,
        );
      },
    );

    test('adds the links to the current profile made of links, so the nodes '
        'of one server stay together', () async {
      final setup = _RecordingSetupAction();
      final scoped = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(TestProfiles.new),
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          setupActionProvider.overrideWith(() => setup),
        ],
      );
      addTearDown(scoped.dispose);
      globalState.container = scoped;
      decodesTo(naive, [
        {'name': 'A', 'type': 'naive', 'server': 'a.example.com'},
      ]);
      decodesTo(hy2, [
        {'name': 'A', 'type': 'hysteria2', 'server': 'a.example.com'},
      ]);
      final action = scoped.read(profilesActionProvider.notifier);

      await action.addShareLinks([naive]);
      await action.addShareLinks([hy2]);

      final profile = scoped.read(profilesProvider).single;
      expect(scoped.read(currentProfileIdProvider), profile.id);
      expect(profile.label, 'A');
      expect(
        [for (final proxy in await savedProxies(profile)) proxy['type']],
        ['naive', 'hysteria2'],
      );
      expect(
        [for (final proxy in await savedProxies(profile)) proxy['name']],
        ['A', 'A-01'],
      );
      expect(setup.applies, 1);
    });
  });

  group('addProfilesFromLinks with share links', () {
    const links = [
      'vless://id@hk.example.com:443#HK',
      'trojan://pass@hk2.example.com:443#HK',
      'ss://YWVzLTEyOC1nY206cGFzcw@ss.example.com:8388',
    ];

    test('makes one profile of all their proxies', () async {
      when(() => core.decodeShareLinks(links)).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
          [
            {'name': 'HK', 'type': 'trojan', 'server': 'hk2.example.com'},
          ],
          [
            {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
          ],
        ],
      );

      await container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks(links);

      final profile = container.read(profilesProvider).single;
      expect(profile.type, ProfileType.file);
      expect(
        profile.label,
        currentAppLocalizations.proxiesProfileLabel('HK', 3),
      );
      expect(
        [for (final proxy in await savedProxies(profile)) proxy['name']],
        ['HK', 'HK-01', 'ss.example.com'],
      );
      verify(() => core.decodeShareLinks(links)).called(1);
    });

    testWidgets('names the link no proxy can be read from and adds nothing', (
      tester,
    ) async {
      when(() => core.decodeShareLinks(links)).thenAnswer(
        (_) async => [
          [
            {'name': 'HK', 'type': 'vless', 'server': 'hk.example.com'},
          ],
          const [],
          [
            {'name': '', 'type': 'ss', 'server': 'ss.example.com'},
          ],
        ],
      );
      await pumpHost(tester);

      await container
          .read(profilesActionProvider.notifier)
          .addProfilesFromLinks(links);
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();

      final l10n = currentAppLocalizations;
      expect(
        find.text(
          l10n.failedItem(links.first, l10n.shareLinkUnreadable(links[1])),
        ),
        findsOne,
      );
      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.validateConfig(any()));
    });
  });

  group('servers filled in by hand', () {
    const manual = Profile(
      id: 1,
      label: 'Manual',
      type: ProfileType.custom,
      autoUpdateDuration: Duration.zero,
    );

    Future<void> keep(
      List<Map<String, dynamic>> servers, {
      List<String> listed = const [],
    }) async {
      final testDatabase = db.Database(NativeDatabase.memory());
      db.database = testDatabase;
      addTearDown(testDatabase.close);
      for (final (index, server) in servers.indexed) {
        await testDatabase.customProxies.put(
          CustomProxy(
            id: index + 1,
            definition: server,
            order: '$index',
          ).toCompanion(),
        );
      }
      await testDatabase.profiles.put(manual.toCompanion());
      await testDatabase.proxyGroups.put(
        ProxyGroup(
          id: 7,
          name: 'Exit',
          type: GroupType.Selector,
          proxies: listed,
        ).toCompanion(manual.id),
      );
    }

    Map<String, dynamic> server(String? name, [String type = 'ss']) => {
      'name': ?name,
      'type': type,
      'server': 'a.example',
      'port': 443,
    };

    ProfilesAction action() => container.read(profilesActionProvider.notifier);

    test('that no manual profile lists become a subscription', () async {
      await keep(
        [
          server('Used'),
          {...server('Spare'), 'dialer-proxy': 'Used'},
          server('Out', 'direct'),
          server('Bad', 'nope'),
          server('Spare'),
          server(null),
          server('DIRECT'),
        ],
        listed: ['Used', 'Gone'],
      );
      (container.read(profilesProvider.notifier) as TestProfiles).replace([
        manual,
      ]);
      container.listen(currentProfileIdProvider, (_, _) {});
      container.read(currentProfileIdProvider.notifier).value = manual.id;
      when(() => core.validateProxies(any())).thenAnswer((call) async {
        final asked = call.positionalArguments.single as List;
        return {
          for (final (index, proxy) in asked.indexed)
            if (proxy['type'] == 'nope') index: 'unsupported type',
        };
      });

      final saved = await action().saveUnlistedServers();

      expect(container.read(profilesProvider), [manual, saved]);
      expect(container.read(currentProfileIdProvider), manual.id);
      expect(saved!.type, ProfileType.file);
      expect(saved.label, currentAppLocalizations.customServersName);
      expect(await savedProxies(saved), [
        server('Spare'),
        server('Spare-01'),
        server('a.example'),
        server('DIRECT-01'),
      ]);
      verify(() => core.validateConfig(any())).called(1);
      expect(
        [for (final proxy in await action().unlistedServers()) proxy.name],
        ['Spare', 'Bad', 'Spare', '', 'DIRECT'],
      );
    });

    test('the Core refuses, or none at all, save nothing', () async {
      when(() => core.validateProxies(any())).thenAnswer((call) async {
        final asked = call.positionalArguments.single as List;
        return {for (var i = 0; i < asked.length; i++) i: 'unsupported type'};
      });

      await keep([server('Bad', 'nope')]);
      expect(await action().saveUnlistedServers(), isNull);
      await keep([server('Used')], listed: ['Used']);
      expect(await action().unlistedServers(), isEmpty);
      expect(await action().saveUnlistedServers(), isNull);

      expect(container.read(profilesProvider), isEmpty);
      verifyNever(() => core.validateConfig(any()));
    });
  });

  test('a delete names the manual profiles that take servers from the '
      'subscription', () async {
    final testDatabase = db.Database(NativeDatabase.memory());
    db.database = testDatabase;
    addTearDown(testDatabase.close);
    const subscription = Profile(
      id: 5,
      label: 'Airport',
      url: 'https://example.com/sub',
      type: ProfileType.url,
      autoUpdateDuration: Duration.zero,
    );
    final manuals = [
      for (final (id, label) in const [(1, 'Uses it'), (2, 'Does not')])
        Profile(
          id: id,
          label: label,
          type: ProfileType.custom,
          autoUpdateDuration: Duration.zero,
        ),
    ];
    final profiles = [subscription, ...manuals];
    (container.read(profilesProvider.notifier) as TestProfiles).replace(
      profiles,
    );
    for (final profile in profiles) {
      await testDatabase.profiles.put(profile.toCompanion());
    }
    await testDatabase.proxyGroups.put(
      const ProxyGroup(
        id: 7,
        name: 'Exit',
        type: GroupType.Selector,
        use: ['Airport'],
      ).toCompanion(1),
    );

    final users = await container
        .read(profilesActionProvider.notifier)
        .providerUsers(subscription);

    expect([for (final profile in users) profile.label], ['Uses it']);
  });
}

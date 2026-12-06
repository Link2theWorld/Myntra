import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/panel_client.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/profiles/panel_server.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_panel.dart';
import '../helpers/preferences.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

const _tokyo = PanelServer(
  id: 'tokyo',
  name: 'Tokyo',
  url: 'https://tokyo.example.com/mintyx',
  fingerprint: fakePanelCertificate,
);
const _osaka = PanelServer(
  id: 'osaka',
  name: 'Osaka',
  url: 'https://osaka.example.com',
  fingerprint: fakePanelCertificate,
);

void main() {
  late FakeSecretStore store;
  late FakePanels panels;

  setUp(() {
    store = FakeSecretStore()
      ..secrets.addAll({_tokyo.id: fakePanelToken, _osaka.id: fakePanelToken});
    panels = FakePanels();
  });

  Future<ProviderContainer> pumpProfiles(
    WidgetTester tester, {
    List<Profile> profiles = const [],
    List<PanelServer> servers = const [_tokyo, _osaka],
  }) async {
    await mockPreferences({'panel_servers': json.encode(servers)});
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles(profiles)),
        currentProfileIdProvider.overrideWithBuild(
          (_, _) => profiles.firstOrNull?.id,
        ),
        ...panels.overrides(store),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = const Size(900, 800);
    container.read(panelServersProvider);
    await tester.runAsync(pumpEventQueue);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: HostApp(
          navigatorKey: globalState.navigatorKey,
          locale: const Locale('en'),
          builder: (context, child) => wrapAppScopes(context, child!),
          home: const ProfilesView(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('each panel shows Xray, its lines, visitors and traffic, or '
      'why it cannot be reached', (tester) async {
    panels.failures[_osaka.name] = const PanelException(
      status: 401,
      code: 'unauthorized',
    );
    await pumpProfiles(tester, profiles: [Profile.normal(label: 'mine')]);
    final l = currentAppLocalizations;

    expect(find.text(l.panelServers), findsOneWidget);
    expect(find.text('mine'), findsOneWidget);
    expect(find.text('Tokyo'), findsOneWidget);
    expect(
      find.textContaining(
        '${l.xrayRunning} · ${l.panelLinesCount(2)} · '
        '${l.panelVisitorsCount(5)} · ',
      ),
      findsOneWidget,
    );
    expect(find.text('Osaka'), findsOneWidget);
    expect(
      find.text('${l.panelUnreachable} · ${l.panelUnauthorized}'),
      findsOneWidget,
    );
  });

  testWidgets('panels alone keep the page out of its empty state', (
    tester,
  ) async {
    await pumpProfiles(tester, servers: const [_tokyo]);

    expect(find.byType(NullStatus), findsNothing);
    expect(find.text('Tokyo'), findsOneWidget);
  });

  testWidgets('without panels the section is not shown', (tester) async {
    await pumpProfiles(
      tester,
      profiles: [Profile.normal(label: 'mine')],
      servers: const [],
    );

    expect(find.text(currentAppLocalizations.panelServers), findsNothing);
  });

  testWidgets('a panel opens its lines and visitors, each with a switch', (
    tester,
  ) async {
    panels
      ..lines = const [
        PanelLine(
          id: 1,
          name: 'Tokyo REALITY',
          protocol: 'vless-reality',
          port: 443,
        ),
      ]
      ..visitors = const [
        PanelVisitor(id: 3, name: 'Alice', usedUp: 512, usedDown: 512),
        PanelVisitor(id: 4, name: 'Bob', disabled: 'quota'),
      ];
    await pumpProfiles(tester, servers: const [_tokyo]);

    await tester.tap(find.text('Tokyo'));
    await tester.pumpAndSettle();

    expect(find.byType(PanelServerView), findsOneWidget);
    expect(find.text('Tokyo REALITY'), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Bob'), findsOneWidget);

    Switch switchOf(String name) => tester.widget<Switch>(
      find.descendant(
        of: find.ancestor(
          of: find.text(name),
          matching: find.byType(DecorationListItem),
        ),
        matching: find.byType(Switch),
      ),
    );
    expect(switchOf('Tokyo REALITY').value, isTrue);
    expect(switchOf('Alice').value, isTrue);
    expect(switchOf('Bob').value, isFalse);
    expect(switchOf('Bob').onChanged, isNull);

    switchOf('Tokyo REALITY').onChanged!(false);
    switchOf('Alice').onChanged!(false);
    await tester.pumpAndSettle();

    expect(panels.calls, containsAll(['line 1 false', 'visitor 3 false']));
  });
}

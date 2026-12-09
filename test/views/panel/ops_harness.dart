import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/profiles/panel/destinations.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

import '../../helpers/fake_panel.dart';
import '../../helpers/preferences.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

const opsServer = PanelServer(
  id: 'tokyo',
  name: 'Tokyo',
  url: 'https://tokyo.example.com/mintyx',
  fingerprint: fakePanelCertificate,
);

/// Opens [page] on its own, as the panel's hub would push it.
Future<ProviderContainer> pumpOpsPage(
  WidgetTester tester,
  FakePanels panels,
  Widget page, {
  bool settle = true,
  List<PanelServer> servers = const [opsServer],
  List<Override> overrides = const [],
  List<ProviderObserver>? observers,
}) async {
  final store = FakeSecretStore()
    ..secrets.addAll({for (final server in servers) server.id: fakePanelToken});
  await mockPreferences({'panel_servers': json.encode(servers)});
  tester.view.physicalSize = const Size(900, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    observers: observers,
    overrides: [
      profilesProvider.overrideWith(() => TestProfiles(const [])),
      currentProfileIdProvider.overrideWithBuild((_, _) => null),
      ...panels.overrides(store),
      ...overrides,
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
        home: page,
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump();
  }
  return container;
}

/// Taps the confirmation of a message dialog, whose title may read the same.
Future<void> tapDialogButton(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(TextButton, label));
  await tester.pumpAndSettle();
}

/// Shows [tab] of the panel desktop, as a tap on its dock does.
Future<void> openPanelTab(WidgetTester tester, PanelDesktopTab tab) async {
  await tester.tap(
    find.descendant(
      of: find.byType(NavigationDock),
      matching: find.text(tab.label(currentAppLocalizations)),
    ),
  );
  await tester.pumpAndSettle();
}

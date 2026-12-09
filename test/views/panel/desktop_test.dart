import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/providers/panel_overview.dart';
import 'package:fl_clash/providers/panel_sign_in.dart';
import 'package:fl_clash/views/profiles/panel/desktop_tabs.dart';
import 'package:fl_clash/views/profiles/panel/destinations.dart';
import 'package:fl_clash/views/profiles/panel/visitors_detail.dart';
import 'package:fl_clash/views/profiles/panel/visitors_form.dart';
import 'package:fl_clash/views/profiles/panel_server.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderBase;
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_panel.dart';
import 'ops_harness.dart';

const _osaka = PanelServer(
  id: 'osaka',
  name: 'Osaka',
  url: 'https://osaka.example.com/mintyx',
  fingerprint: fakePanelCertificate,
);
const _servers = [opsServer, _osaka];

/// Every panel provider the container makes that goes once unwatched.
final class _MadeProviders extends ProviderObserver {
  final made = <ProviderBase<Object?>>{};

  @override
  void didAddProvider(ProviderObserverContext context, Object? value) {
    final provider = context.provider;
    if (provider.isAutoDispose && (provider.name ?? '').startsWith('panel')) {
      made.add(provider);
    }
  }
}

Finder _inBar(Finder finder) =>
    find.descendant(of: find.byType(AppBar), matching: finder);

Finder _onDock(String label) => find.descendant(
  of: find.byType(NavigationDock),
  matching: find.text(label),
);

int _selectedTab(WidgetTester tester) =>
    tester.widget<NavigationDock>(find.byType(NavigationDock)).selectedIndex;

Element _tabOf<T extends Widget>(WidgetTester tester) =>
    tester.element(find.byType(T, skipOffstage: false));

Future<void> _press(
  WidgetTester tester,
  LogicalKeyboardKey key, {
  bool settle = true,
}) async {
  final modifier = controlSingleActivator(key).meta
      ? LogicalKeyboardKey.metaLeft
      : LogicalKeyboardKey.controlLeft;
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(modifier);
  await (settle ? tester.pumpAndSettle() : tester.pump());
}

void main() {
  late FakePanels panels;

  setUp(() {
    panels = FakePanels()
      ..lines = const [
        PanelLine(
          id: 1,
          name: 'Tokyo REALITY',
          protocol: 'vless-reality',
          port: 443,
        ),
      ]
      ..visitors = const [PanelVisitor(id: 3, name: 'Alice')]
      ..visitorLists['Osaka'] = const [PanelVisitor(id: 7, name: 'Carol')];
  });

  Future<ProviderContainer> pumpDesktop(WidgetTester tester) => pumpOpsPage(
    tester,
    panels,
    PanelServerView(serverId: 'tokyo'),
    servers: _servers,
  );

  int asked(String call) =>
      panels.requests.where((request) => request == 'Tokyo $call').length;

  testWidgets('the dock switches between the four sections, building each on '
      'its first visit and keeping it, still and out of view, after', (
    tester,
  ) async {
    await pumpDesktop(tester);
    final l = currentAppLocalizations;

    expect(_selectedTab(tester), PanelDesktopTab.overview.index);
    for (final tab in PanelDesktopTab.values) {
      expect(_onDock(tab.label(l)), findsOneWidget);
    }
    expect(find.text('Xray'), findsOneWidget);
    expect(find.byType(PanelLinesTab, skipOffstage: false), findsNothing);
    expect(find.byType(PanelVisitorsTab, skipOffstage: false), findsNothing);
    expect(find.byType(PanelManageGrid, skipOffstage: false), findsNothing);

    await tester.tap(_onDock(l.panelLines));
    await tester.pump();
    double opacity() => tester
        .widget<FadeTransition>(
          find
              .ancestor(
                of: find.byType(PanelLinesTab),
                matching: find.byType(FadeTransition),
              )
              .first,
        )
        .opacity
        .value;
    expect(opacity(), 0);
    await tester.pump(const Duration(milliseconds: 150));
    expect(opacity(), 1);
    await tester.pumpAndSettle();

    expect(_selectedTab(tester), PanelDesktopTab.lines.index);
    expect(find.text('Tokyo REALITY'), findsOneWidget);
    expect(find.text('Xray'), findsNothing);
    final page = tester.element(find.byType(PanelLinesTab));
    expect(MediaQuery.paddingOf(page).top, greaterThan(0));
    expect(
      page.bottomInset,
      NavigationDock.insetOf(tester.element(find.byType(NavigationDock))),
    );

    await openPanelTab(tester, PanelDesktopTab.visitors);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Tokyo REALITY'), findsNothing);
    final lines = _tabOf<PanelLinesTab>(tester);
    expect(TickerMode.valuesOf(lines).enabled, isFalse);
    expect(PageActivityScope.isActiveOf(lines), isFalse);
    expect(
      TickerMode.valuesOf(_tabOf<PanelVisitorsTab>(tester)).enabled,
      isTrue,
    );

    await openPanelTab(tester, PanelDesktopTab.lines);
    expect(_tabOf<PanelLinesTab>(tester), same(lines));
    expect(TickerMode.valuesOf(lines).enabled, isTrue);

    await openPanelTab(tester, PanelDesktopTab.manage);
    for (final page in PanelManagePage.values) {
      expect(find.text(page.label(l)), findsOneWidget);
    }
    expect(find.byType(PanelServerView), findsOneWidget);
  });

  testWidgets('only the section in view asks the panel again, and the '
      'overview asks once more as it comes back', (tester) async {
    await pumpDesktop(tester);
    final (status, host) = (asked('status'), asked('hostHealth'));
    expect(asked('visitors'), 0);

    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(asked('status'), status + 1);
    expect(asked('hostHealth'), host + 1);
    expect(asked('visitors'), 0);

    await openPanelTab(tester, PanelDesktopTab.lines);
    await tester.pump(const Duration(seconds: 90));
    await tester.pumpAndSettle();
    expect(asked('status'), status + 1);
    expect(asked('hostHealth'), host + 1);
    expect(asked('visitors'), 0);

    await openPanelTab(tester, PanelDesktopTab.visitors);
    expect(asked('visitors'), 1);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(asked('visitors'), 2);
    expect(asked('status'), status + 1);

    await openPanelTab(tester, PanelDesktopTab.manage);
    await tester.pump(const Duration(seconds: 90));
    await tester.pumpAndSettle();
    expect(asked('visitors'), 2);
    expect(asked('status'), status + 1);

    await openPanelTab(tester, PanelDesktopTab.overview);
    expect(asked('status'), status + 2);
    expect(asked('hostHealth'), host + 2);
  });

  testWidgets('a panel that never answered shows no dock until it does', (
    tester,
  ) async {
    panels.failures['Tokyo'] = DioException(
      requestOptions: RequestOptions(),
      type: DioExceptionType.connectionTimeout,
    );
    await pumpDesktop(tester);
    final l = currentAppLocalizations;

    expect(find.text(l.panelUnreachable), findsOneWidget);
    expect(find.byType(NavigationDock), findsNothing);

    await _press(tester, LogicalKeyboardKey.digit2);
    expect(find.byType(PanelLinesTab, skipOffstage: false), findsNothing);

    panels.failures.clear();
    await tester.tap(find.text(l.retry));
    await tester.pumpAndSettle();

    expect(find.text(l.panelUnreachable), findsNothing);
    expect(find.byType(NavigationDock), findsOneWidget);
    expect(find.text('Xray'), findsOneWidget);
  });

  testWidgets('the overview opens the lines and visitors from their tiles', (
    tester,
  ) async {
    await pumpDesktop(tester);
    final l = currentAppLocalizations;

    Finder row(String title) =>
        find.descendant(of: find.byType(Card), matching: find.text(title));
    await tester.tap(row(l.panelLines));
    await tester.pumpAndSettle();
    expect(_selectedTab(tester), PanelDesktopTab.lines.index);

    await openPanelTab(tester, PanelDesktopTab.overview);
    await tester.tap(row(l.panelVisitors));
    await tester.pumpAndSettle();
    expect(_selectedTab(tester), PanelDesktopTab.visitors.index);
    expect(find.text('Alice'), findsOneWidget);
  });

  testWidgets('the keyboard switches sections, refreshes and adds to the '
      'section in view, only while the desktop is in front', (tester) async {
    await pumpDesktop(tester);

    await _press(tester, LogicalKeyboardKey.digit3);
    expect(_selectedTab(tester), PanelDesktopTab.visitors.index);
    await _press(tester, LogicalKeyboardKey.digit4);
    expect(_selectedTab(tester), PanelDesktopTab.manage.index);
    await _press(tester, LogicalKeyboardKey.keyN);
    expect(find.byType(PanelVisitorForm), findsNothing);
    await _press(tester, LogicalKeyboardKey.digit1);
    expect(_selectedTab(tester), PanelDesktopTab.overview.index);

    final status = asked('status');
    final answer = panels.gates['Tokyo status'] = Completer<void>();
    await _press(tester, LogicalKeyboardKey.keyR, settle: false);
    await _press(tester, LogicalKeyboardKey.keyR, settle: false);
    expect(asked('status'), status + 1);
    answer.complete();
    panels.gates.remove('Tokyo status');
    await tester.pumpAndSettle();
    expect(asked('status'), status + 1);

    await _press(tester, LogicalKeyboardKey.digit3);
    await _press(tester, LogicalKeyboardKey.keyN);
    expect(find.byType(PanelVisitorForm), findsOneWidget);

    await _press(tester, LogicalKeyboardKey.digit2);
    expect(_selectedTab(tester), PanelDesktopTab.visitors.index);
    await _press(tester, LogicalKeyboardKey.keyR);
    expect(asked('status'), status + 1);

    Navigator.of(tester.element(find.byType(PanelVisitorForm))).pop();
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.digit2);
    await _press(tester, LogicalKeyboardKey.keyN);
    expect(find.text('NaiveProxy'), findsOneWidget);
  });

  testWidgets('⌘K takes the desktop to the section, management page, '
      'visitor, server or line it finds by name, each where it lies', (
    tester,
  ) async {
    await pumpDesktop(tester);
    final l = currentAppLocalizations;

    Future<void> quickOpen(String name) async {
      await _press(tester, LogicalKeyboardKey.keyK);
      await tester.enterText(find.byType(EditableText), name);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await quickOpen(PanelDesktopTab.manage.label(l));
    expect(_selectedTab(tester), PanelDesktopTab.manage.index);

    await quickOpen(PanelManagePage.reach.label(l));
    final reach = find.byType(
      PanelManagePage.reach.page(opsServer.id).runtimeType,
    );
    expect(reach, findsOneWidget);
    Navigator.of(tester.element(reach)).pop();
    await tester.pumpAndSettle();

    await quickOpen('Alice');
    final visitor = find.byType(PanelVisitorView);
    expect(visitor, findsOneWidget);
    Navigator.of(tester.element(visitor)).pop();
    await tester.pumpAndSettle();
    expect(_selectedTab(tester), PanelDesktopTab.visitors.index);

    await quickOpen('Osaka');
    expect(_inBar(find.text('Osaka')), findsOneWidget);
    expect(find.text('Carol'), findsOneWidget);

    await quickOpen('Tokyo REALITY');
    expect(_selectedTab(tester), PanelDesktopTab.lines.index);
    expect(find.text(l.panelLineEdit), findsWidgets);
  });

  testWidgets('the title menu switches to another server in place, keeping '
      'the section in view', (tester) async {
    await pumpDesktop(tester);
    await openPanelTab(tester, PanelDesktopTab.visitors);
    final navigator = Navigator.of(
      tester.element(find.byType(PanelServerView)),
    );
    expect(find.text('Alice'), findsOneWidget);

    await tester.tap(_inBar(find.text('Tokyo')));
    await tester.pumpAndSettle();
    expect(find.text('Tokyo'), findsOneWidget);
    final osaka = panels.gates['Osaka'] = Completer<void>();
    await tester.tap(find.text('Osaka'));
    for (var frame = 0; frame < 4; frame++) {
      await tester.pump(const Duration(milliseconds: 500));
    }

    expect(find.text('Alice'), findsNothing);
    expect(find.byType(NavigationDock), findsOneWidget);

    osaka.complete();
    panels.gates.remove('Osaka');
    await tester.pumpAndSettle();

    expect(_inBar(find.text('Osaka')), findsOneWidget);
    expect(_selectedTab(tester), PanelDesktopTab.visitors.index);
    expect(find.text('Carol'), findsOneWidget);
    expect(find.text('Alice'), findsNothing);
    expect(find.byType(PanelServerView), findsOneWidget);
    expect(
      Navigator.of(tester.element(find.byType(PanelServerView))),
      same(navigator),
    );
    expect(find.byType(PanelLinesTab, skipOffstage: false), findsNothing);

    await tester.tap(_inBar(find.text('Osaka')));
    await tester.pumpAndSettle();
    expect(find.text('Osaka'), findsOneWidget);
    await tester.tap(find.text('Tokyo'));
    await tester.pumpAndSettle();
    expect(find.text('Alice'), findsOneWidget);
  });

  testWidgets('the manage grid opens each management page, with sign-in '
      'under the grid where login keys are kept', (tester) async {
    panels.loginKeys = FakeLoginKeys();
    final container = await pumpDesktop(tester);
    final l = currentAppLocalizations;
    expect(container.exists(panelSignInProvider(opsServer.id)), isFalse);

    await openPanelTab(tester, PanelDesktopTab.manage);
    expect(container.exists(panelSignInProvider(opsServer.id)), isTrue);
    expect(
      tester.getTopLeft(find.text(l.panelSignInMode)).dy,
      greaterThan(tester.getTopLeft(find.text(l.panelAccount)).dy),
    );

    for (final page in PanelManagePage.values) {
      await tester.tap(find.text(page.label(l)));
      await tester.pumpAndSettle();
      final type = page.page(opsServer.id).runtimeType;
      expect(find.byType(type), findsOneWidget, reason: page.name);

      Navigator.of(tester.element(find.byType(type))).pop();
      await tester.pumpAndSettle();
      expect(_selectedTab(tester), PanelDesktopTab.manage.index);
    }

    await tester.tap(find.text(l.panelReach));
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.digit1);
    Navigator.of(
      tester.element(
        find.byType(PanelManagePage.reach.page(opsServer.id).runtimeType),
      ),
    ).pop();
    await tester.pumpAndSettle();
    expect(_selectedTab(tester), PanelDesktopTab.manage.index);
  });

  testWidgets('an overview that answers while another section shows is '
      'asked again once the overview shows', (tester) async {
    await pumpOpsPage(
      tester,
      panels,
      PanelServerView(serverId: 'tokyo'),
      servers: _servers,
    );
    int askedOsaka() =>
        panels.requests.where((request) => request == 'Osaka status').length;
    await openPanelTab(tester, PanelDesktopTab.visitors);
    await tester.tap(_inBar(find.text('Tokyo')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Osaka'));
    await tester.pumpAndSettle();

    expect(find.text('Carol'), findsOneWidget);
    expect(askedOsaka(), 1);

    await openPanelTab(tester, PanelDesktopTab.overview);

    expect(askedOsaka(), 2);
  });

  testWidgets('the page the mobile layout reopens from the same widget comes '
      'back on the server and section it was left on; one opened anew starts '
      'over', (tester) async {
    final page = PanelServerView(serverId: 'tokyo');
    await pumpOpsPage(tester, panels, page, servers: _servers);
    await openPanelTab(tester, PanelDesktopTab.visitors);
    await tester.tap(_inBar(find.text('Tokyo')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Osaka'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(const SizedBox());
    await pumpOpsPage(tester, panels, page, servers: _servers);
    expect(_inBar(find.text('Osaka')), findsOneWidget);
    expect(_selectedTab(tester), PanelDesktopTab.visitors.index);
    expect(find.text('Carol'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await pumpOpsPage(
      tester,
      panels,
      PanelServerView(serverId: 'tokyo'),
      servers: _servers,
    );
    expect(_inBar(find.text('Tokyo')), findsOneWidget);
    expect(_selectedTab(tester), PanelDesktopTab.overview.index);
  });

  testWidgets('every panel provider the desktop watched goes once it closes', (
    tester,
  ) async {
    final observer = _MadeProviders();
    final container = await pumpOpsPage(
      tester,
      panels,
      const Text('Servers'),
      servers: _servers,
      observers: [observer],
    );
    expect(observer.made, isEmpty);

    unawaited(
      BaseNavigator.push(
        tester.element(find.text('Servers')),
        PanelServerView(serverId: 'tokyo'),
      ),
    );
    await tester.pumpAndSettle();
    for (final tab in PanelDesktopTab.values.reversed) {
      await openPanelTab(tester, tab);
    }
    await tester.tap(_inBar(find.text('Tokyo')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Osaka'));
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.keyK);
    expect(find.byType(SearchField), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(SearchField), findsNothing);

    expect(
      observer.made,
      containsAll(<ProviderBase<Object?>>[
        for (final id in [opsServer.id, _osaka.id]) ...[
          panelOverviewProvider(id),
          panelLinesProvider(id),
          panelVisitorsProvider(id),
          panelHostHealthProvider(id),
        ],
      ]),
    );

    Navigator.of(tester.element(find.byType(PanelServerView))).pop();
    await tester.pumpAndSettle();

    expect(find.byType(PanelServerView), findsNothing);
    for (final provider in observer.made) {
      expect(container.exists(provider), isFalse, reason: '$provider');
    }
  });
}

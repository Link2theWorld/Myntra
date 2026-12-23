import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/views/profiles/panel/apps.dart';
import 'package:fl_clash/views/profiles/panel/desktop/desktop_apps.dart';
import 'package:fl_clash/views/profiles/panel/desktop/desktop_icons.dart';
import 'package:fl_clash/views/profiles/panel/desktop/dock.dart';
import 'package:fl_clash/views/profiles/panel/desktop/window_frame.dart';
import 'package:fl_clash/views/profiles/panel/software/catalog.dart';
import 'package:fl_clash/views/profiles/panel/terminal.dart';
import 'package:fl_clash/views/profiles/panel_server.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/context_menu.dart';
import '../../helpers/fake_panel.dart';
import 'ops_harness.dart';

const _docker = PanelApp(
  id: 'docker',
  category: 'container',
  service: true,
  installed: true,
  status: 'running',
);
const _codex = PanelApp(
  id: 'codex',
  category: 'ai',
  installed: true,
  open: PanelAppOpen(kind: 'cli', command: 'codex'),
);
const _software = [
  PanelApp(
    id: 'nginx',
    category: 'web',
    service: true,
    installed: true,
    status: 'running',
  ),
  PanelApp(id: 'caddy', category: 'web', service: true, installed: true),
  _docker,
  PanelApp(id: 'vnstat', category: 'tools', service: true, installed: true),
  PanelApp(id: 'iperf3', category: 'tools', installed: true),
  PanelApp(id: 'htop', category: 'tools', installed: true),
  PanelApp(id: 'fail2ban', category: 'tools', service: true, installed: true),
  PanelApp(id: 'claude-code', category: 'ai', installed: true),
  _codex,
  PanelApp(id: panelHermesId, category: 'ai', installed: true),
];

void main() {
  late FakePanels panels;

  setUp(
    () =>
        panels = FakePanels()
          ..apps = const PanelApps(supported: true, apps: _software),
  );

  String label(String id) => panelAppLabel(currentAppLocalizations, id);

  Finder onDesktop(String label) => find.descendant(
    of: find.byType(PanelDesktopIcons),
    matching: findLabeled(label),
  );

  Finder onDock(String label) =>
      find.descendant(of: find.byType(PanelDock), matching: findLabeled(label));

  Finder inMenu(String label) =>
      find.descendant(of: find.byType(PopupMenu), matching: find.text(label));

  Set<PanelDesktopApp> dots(WidgetTester tester) =>
      tester.widget<PanelDock>(find.byType(PanelDock)).running;

  Set<PanelDesktopApp> spinning(WidgetTester tester) =>
      tester.widget<PanelDesktopIcons>(find.byType(PanelDesktopIcons)).busy;

  Future<void> pumpDesktop(WidgetTester tester) => pumpOpsPage(
    tester,
    panels,
    PanelServerView(serverId: 'tokyo'),
    size: const Size(1280, 900),
  );

  Future<void> menuOf(WidgetTester tester, Finder icon) async {
    await rightClick(tester, icon);
    await tester.pumpAndSettle();
  }

  testWidgets('every piece of software opens with a double click and keeps '
      'its dot in the dock until its window closes', (tester) async {
    await pumpDesktop(tester);
    final l = currentAppLocalizations;

    for (final app in _software) {
      final icon = tester.getCenter(onDesktop(label(app.id)));
      await tester.tapAt(icon, kind: PointerDeviceKind.mouse);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(icon, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();

      final software = PanelSoftwareApp(app.id);
      expect(
        tester.widget<PanelWindowView>(frontPanelWindow).window.app,
        software,
      );
      expect(dots(tester), {software});

      Future<void> press(String control) async {
        await tester.tap(
          find.descendant(of: frontPanelWindow, matching: findLabeled(control)),
        );
        await tester.pumpAndSettle();
      }

      await press(l.minimize);
      expect(dots(tester), {software});
      await tester.tap(onDock(label(app.id)));
      await tester.pumpAndSettle();
      await press(l.close);
      expect(dots(tester), isEmpty);
    }
  });

  testWidgets('software is asked about only while its window is open', (
    tester,
  ) async {
    Future<Set<String>> asked() async {
      final from = panels.calls.length;
      await tester.pump(const Duration(seconds: 61));
      await tester.pump(const Duration(seconds: 1));
      return {
        for (final call in panels.calls.skip(from)) call.split(' ').first,
      };
    }

    panels.apps = PanelApps(
      supported: true,
      apps: [
        for (final app in _software)
          app.service ? app.copyWith(status: 'running') : app,
      ],
    );
    await pumpDesktop(tester);
    final desktop = await asked();

    for (final app in _software) {
      await tester.tap(onDock(label(app.id)));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 61));
      await tester.tap(
        find.descendant(
          of: frontPanelWindow,
          matching: findLabeled(currentAppLocalizations.close),
        ),
      );
      await tester.pumpAndSettle();
      expect(await asked(), desktop, reason: app.id);
    }
  });

  testWidgets('an icon\'s menu stops the software and shows it at work', (
    tester,
  ) async {
    await pumpDesktop(tester);
    final l = currentAppLocalizations;

    await menuOf(tester, onDesktop(label('docker')));
    for (final item in [
      l.panelAppOpen,
      l.panelOpenInTerminal,
      l.restart,
      l.panelAppStop,
      l.panelAppUninstall,
    ]) {
      expect(inMenu(item), findsOneWidget, reason: item);
    }
    await tester.tap(inMenu(l.panelAppStop));
    await tester.pumpAndSettle();
    expect(find.text(l.panelAppStopConfirm('Docker')), findsOneWidget);

    final job = PanelAppJob(
      app: 'docker',
      action: 'stop',
      startedAt: DateTime(2026),
    );
    panels.apps = panels.apps.copyWith(job: job);
    await tester.tap(find.widgetWithText(TextButton, l.panelAppStop));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(panels.calls, contains('app docker stop'));
    expect(spinning(tester), {const PanelSoftwareApp('docker')});

    panels.apps = panels.apps.copyWith(job: job.copyWith(state: 'done'));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(spinning(tester), isEmpty);
    expect(find.text(l.panelAppDoneStop('Docker')), findsOneWidget);
  });

  testWidgets('a stopped one offers to start instead', (tester) async {
    await pumpDesktop(tester);
    final l = currentAppLocalizations;

    await menuOf(tester, onDock(label('vnstat')));
    expect(inMenu(l.panelAppStop), findsNothing);
    await tester.tap(inMenu(l.panelAppStart));
    await tester.pumpAndSettle();
    expect(panels.calls, contains('app vnstat start'));
  });

  testWidgets('a menu opens the software in a terminal window', (tester) async {
    await pumpDesktop(tester);
    final l = currentAppLocalizations;

    await menuOf(tester, onDesktop(label('codex')));
    expect(inMenu(l.panelAppStart), findsNothing);
    await tester.tap(inMenu(l.panelOpenInTerminal));
    await tester.pumpAndSettle();

    final terminal = tester.widget<PanelTerminalView>(
      find.byType(PanelTerminalView),
    );
    expect(terminal.session?.command, 'codex');
  });

  group('a window with a change not saved', () {
    const guard = PanelSoftwareApp('fail2ban');

    Future<void> press(WidgetTester tester, String control) async {
      await tester.tap(
        find.descendant(of: frontPanelWindow, matching: findLabeled(control)),
      );
      await tester.pumpAndSettle();
    }

    Future<AppLocalizations> change(WidgetTester tester) async {
      await pumpDesktop(tester);
      final l = currentAppLocalizations;
      await tester.tap(onDock(label('fail2ban')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.settings));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Chip, l.panelSpanHours(1)));
      await tester.pumpAndSettle();
      return l;
    }

    setUp(
      () => panels.apps = PanelApps(
        supported: true,
        apps: [
          for (final app in _software)
            app.id == 'fail2ban' ? app.copyWith(status: 'running') : app,
        ],
      ),
    );

    testWidgets('asks as it closes, and goes whole once told not to save', (
      tester,
    ) async {
      final l = await change(tester);

      await press(tester, l.close);
      expect(find.text(l.saveChanges), findsOneWidget);
      expect(dots(tester), {guard});
      await tester.tapAt(const Offset(4, 500));
      await tester.pumpAndSettle();
      expect(find.text(l.saveChanges), findsNothing);
      expect(dots(tester), {guard});

      await press(tester, l.close);
      await tester.tap(find.text(l.panelFilesDiscard));
      await tester.pumpAndSettle();
      expect(dots(tester), isEmpty);
      expect(find.byType(PanelWindowView), findsNothing);
      expect(panels.calls, isNot(contains('updateFail2ban')));
    });

    testWidgets('closes once the server took it', (tester) async {
      final l = await change(tester);

      await press(tester, l.close);
      await tester.tap(find.text(l.save).last);
      await tester.pumpAndSettle();
      expect(panels.calls, contains('updateFail2ban'));
      expect(dots(tester), isEmpty);
    });
  });

  testWidgets('a function\'s menu opens it, and closes it once open', (
    tester,
  ) async {
    await pumpDesktop(tester);
    final l = currentAppLocalizations;
    const lines = PanelFunctionApp(PanelFunction.lines);

    await menuOf(tester, onDock(l.panelLines));
    expect(inMenu(l.close), findsNothing);
    await tester.tap(inMenu(l.panelAppOpen));
    await tester.pumpAndSettle();
    expect(dots(tester), {lines});

    await menuOf(tester, onDock(l.panelLines));
    await tester.tap(inMenu(l.close));
    await tester.pumpAndSettle();
    expect(dots(tester), isEmpty);
  });

  for (final width in [320.0, 375.0]) {
    testWidgets('the app center fits a phone $width wide', (tester) async {
      final opened = <String>[];
      final commands = <String>[];
      await pumpOpsPage(
        tester,
        panels,
        PanelAppsView(
          serverId: 'tokyo',
          onOpenApp: opened.add,
          onOpenTerminal: commands.add,
        ),
        size: Size(width, 2400),
      );
      final l = currentAppLocalizations;
      expect(tester.takeException(), isNull);
      for (final app in _software) {
        final row = tester.getRect(find.text(label(app.id)));
        expect(row.right, lessThan(width));
      }

      await menuOf(tester, find.text(label('codex')));
      await tester.tap(inMenu(l.panelAppOpen));
      await tester.pumpAndSettle();
      expect(opened, ['codex']);

      await menuOf(tester, find.text(label('codex')));
      await tester.tap(inMenu(l.panelOpenInTerminal));
      await tester.pumpAndSettle();
      expect(commands, ['codex']);
    });
  }
}

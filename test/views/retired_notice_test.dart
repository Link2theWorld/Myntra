import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/retired_settings.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/manager/app_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/site_rules.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/retired_notice.dart';
import 'package:fl_clash/views/rules/site_rules_view.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/preferences.dart';
import '../helpers/site_rules.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _Profiles extends ProfilesAction {
  Profile? saved;
  var calls = 0;

  @override
  Future<List<CustomProxy>> unlistedServers() async => const [
    CustomProxy(id: 1, definition: {'name': 'A', 'type': 'ss'}),
    CustomProxy(id: 2, definition: {'name': 'B', 'type': 'ss'}),
  ];

  @override
  Future<Profile?> saveUnlistedServers() async {
    calls++;
    return saved;
  }
}

class _Upgrade extends UpgradeAction {
  _Upgrade(this.used);

  final Set<RetiredFeature> used;

  @override
  Set<RetiredFeature> build() => used;

  void raise(Set<RetiredFeature> features) => state = features;
}

const _rules = SiteRules(
  rules: [
    SiteRule(id: 1, site: 'a.example', to: SiteRoute.block, from: 11),
    SiteRule(
      id: 2,
      site: 'b.example',
      to: SiteRoute.direct,
      from: 12,
      confirmed: false,
    ),
  ],
  dropped: [
    DroppedRule(id: 3, line: 'MATCH,DIRECT', from: 13),
    DroppedRule(id: 4, line: 'X'),
  ],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Profiles profiles;

  setUp(() async {
    await mockPreferences();
    profiles = _Profiles();
  });

  Future<ProviderContainer> open(
    WidgetTester tester,
    Set<RetiredFeature> used, {
    bool isReady = true,
    Locale locale = const Locale('zh'),
    SiteRulesState siteRules = const SiteRulesState(rules: _rules),
  }) async {
    await tester.pumpWidget(
      TestApp(
        locale: locale,
        overrides: [
          upgradeActionProvider.overrideWith(() => _Upgrade(used)),
          profilesActionProvider.overrideWith(() => profiles),
          profilesProvider.overrideWith(TestProfiles.new),
          siteRuleKeeperProvider.overrideWithValue(MemorySiteRules(_rules)),
          siteRuleListProvider.overrideWithBuild((_, _) => siteRules),
        ],
        child: const AppStateManager(child: SizedBox()),
      ),
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AppStateManager)),
    );
    if (isReady) {
      container.read(initProvider.notifier).value = true;
      await tester.pumpAndSettle();
    }
    return container;
  }

  final notice = find.byType(RetiredNotice);

  Future<Set<RetiredFeature>> seen() async =>
      (await preferences.getRetiredFeatures()).seen;

  testWidgets('waits for the start to end and for the window to be seen', (
    tester,
  ) async {
    final container = await open(tester, {
      RetiredFeature.script,
    }, isReady: false);
    expect(notice, findsNothing);

    container.read(appVisibleProvider.notifier).shown = false;
    container.read(initProvider.notifier).value = true;
    await tester.pumpAndSettle();
    expect(notice, findsNothing);

    container.read(appVisibleProvider.notifier).shown = true;
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);
  });

  testWidgets('nothing that is gone was used, and nothing is said', (
    tester,
  ) async {
    await open(tester, const {});
    expect(notice, findsNothing);
  });

  testWidgets('lists what somebody used, and no more', (tester) async {
    await open(tester, {RetiredFeature.webdav, RetiredFeature.certificate});
    final l = currentAppLocalizations;
    expect(find.text(l.retiredTitle), findsOneWidget);
    expect(find.text(l.retiredCertificate), findsOneWidget);
    expect(find.text(l.retiredWebdav), findsOneWidget);
    expect(
      find.descendant(of: notice, matching: find.byType(GlyphIcon)),
      findsNWidgets(2),
    );
    expect(find.text(l.retiredSeeRules), findsNothing);
    expect(await seen(), isEmpty);

    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect(await seen(), {RetiredFeature.webdav, RetiredFeature.certificate});
  });

  testWidgets('counts the rules as they are now and leads to them', (
    tester,
  ) async {
    await open(tester, {
      RetiredFeature.rulesMoved,
      RetiredFeature.rulesConfirm,
      RetiredFeature.rulesDropped,
    });
    final l = currentAppLocalizations;
    expect(find.text(l.retiredRulesMoved(1)), findsOneWidget);
    expect(find.text(l.retiredRulesConfirm(1)), findsOneWidget);
    expect(find.text(l.retiredRulesDropped(2)), findsOneWidget);

    await tester.tap(find.text(l.retiredSeeRules));
    await tester.pumpAndSettle();
    expect(find.byType(SiteRulesView), findsOneWidget);
    expect(await seen(), hasLength(3));
  });

  testWidgets('rules that are gone by now need no word', (tester) async {
    await open(tester, {
      RetiredFeature.rulesMoved,
    }, siteRules: const SiteRulesState());
    expect(notice, findsNothing);
    expect(await seen(), {RetiredFeature.rulesMoved});
  });

  testWidgets('who leaves without an answer is told on the next start, and '
      'not before', (tester) async {
    final container = await open(tester, {RetiredFeature.script});
    unawaited(globalState.navigatorKey.currentState!.maybePop());
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect(await seen(), isEmpty);

    final visible = container.read(appVisibleProvider.notifier);
    visible.shown = false;
    await tester.pumpAndSettle();
    visible.shown = true;
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  });

  testWidgets('what a restore brings back is told of again', (tester) async {
    final container = await open(tester, {RetiredFeature.script});
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();

    (container.read(upgradeActionProvider.notifier) as _Upgrade).raise({
      RetiredFeature.script,
      RetiredFeature.webdav,
    });
    await tester.pumpAndSettle();
    expect(find.text(currentAppLocalizations.retiredScript), findsOneWidget);
    expect(find.text(currentAppLocalizations.retiredWebdav), findsOneWidget);
  });

  testWidgets('servers nobody uses become a subscription at a tap, which '
      'counts as read at once', (tester) async {
    await open(tester, {RetiredFeature.servers, RetiredFeature.script});
    final l = currentAppLocalizations;
    expect(find.text(l.retiredServers(2)), findsOneWidget);

    await tester.tap(find.text(l.retiredKeepServers));
    await tester.pumpAndSettle();
    expect(find.text(l.cannotSave), findsOneWidget);
    expect(await seen(), isEmpty);

    profiles.saved = Profile.normal(label: 'Own');
    await tester.tap(find.text(l.retiredKeepServers));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(profiles.calls, 2);
    expect(find.text(l.retiredKeepServers), findsNothing);
    expect(find.text(l.done), findsOneWidget);
    expect(await seen(), {RetiredFeature.servers});
    expect(notice, findsOneWidget);
  });

  for (final (name, state, textOf)
      in <(String, SiteRulesState, String Function(AppLocalizations l))>[
        (
          'not be read in full',
          const SiteRulesState(lostBlock: true),
          (l) => l.siteRulesPartlyRead,
        ),
        (
          'not be read',
          const SiteRulesState(damaged: true),
          (l) => l.siteRulesBroken,
        ),
        (
          'not be written',
          const SiteRulesState(notSaved: true),
          (l) => l.siteRulesNotSaved,
        ),
      ]) {
    testWidgets('a rule file that could $name is told of once', (tester) async {
      final container = await open(
        tester,
        const {},
        isReady: false,
        siteRules: state,
      );
      final trouble = find.text(textOf(currentAppLocalizations));
      expect(trouble, findsNothing);
      container.read(initProvider.notifier).value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(trouble, findsOneWidget);

      await tester.pump(const Duration(seconds: 20));
      await tester.pumpAndSettle();
      final visible = container.read(appVisibleProvider.notifier);
      visible.shown = false;
      await tester.pumpAndSettle();
      visible.shown = true;
      await tester.pumpAndSettle();
      expect(trouble, findsNothing);
    });
  }

  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('fits a small phone in ${locale.toLanguageTag()}', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 568);
      addTearDown(tester.view.reset);
      await open(tester, RetiredFeature.values.toSet(), locale: locale);
      expect(notice, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(currentAppLocalizations.homeTipDone));
      await tester.pumpAndSettle();
      expect(notice, findsNothing);
    });
  }
}

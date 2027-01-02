import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/common/site_rule_store.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/server_places.dart';
import 'package:fl_clash/providers/site_rules.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/config/general.dart';
import 'package:fl_clash/views/rules/rule_row.dart';
import 'package:fl_clash/views/rules/site_rules_view.dart';
import 'package:fl_clash/views/rules/target_sheet.dart';
import 'package:fl_clash/views/tools.dart';
import 'package:fl_clash/views/usage/request_log.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

import '../helpers/context_menu.dart';
import '../helpers/site_rules.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _Core extends Mock implements CoreHandlerInterface {}

class _Setup extends SetupAction {
  @override
  Future<void> checkProfile() async {}

  @override
  Future<bool> tryProfile() async => true;
}

class _Kept extends MemorySiteRules {
  _Kept({this.damaged = false, this.lostBlock = false});

  final bool damaged;
  final bool lostBlock;

  @override
  Future<KeptSiteRules> load() async =>
      (rules: rules, damaged: damaged, lostBlock: lostBlock);
}

const _id = 88;
const _phone = Size(390, 844);
const _desktop = Size(1100, 800);

const _tokyo = Proxy(name: '东京 Naive', type: 'Naive', server: 'tyo');
const _tokyoHy2 = Proxy(name: '东京 hy2', type: 'Hysteria2', server: 'tyo');
const _seoul = Proxy(name: '首尔 Naive', type: 'Naive', server: 'sel');

Profile _profile(int id, String label) => Profile(
  id: id,
  label: label,
  type: ProfileType.file,
  autoUpdateDuration: Duration.zero,
);

SiteRuleState _state(SiteRuleStatus status, {String? server}) => (
  status: status,
  server: server,
  blocked: status == SiteRuleStatus.serverGone,
  waiting: false,
);

TrackerInfo _request(
  int id,
  String host, {
  String ip = '203.0.113.9',
  String by = '东京 Naive',
}) => TrackerInfo(
  id: '$id',
  start: DateTime(2027, 1, 1, 9, 0, id),
  metadata: Metadata(
    network: 'tcp',
    host: host,
    destinationIP: ip,
    destinationPort: '443',
    process: 'Browser',
  ),
  chains: [by, 'Myntra'],
  rule: 'MATCH',
  rulePayload: '',
);

void main() {
  late ProviderContainer container;
  late MemorySiteRules kept;

  SiteRules rules() => container.read(siteRuleListProvider).rules;

  ProviderContainer containerOf({
    List<ServerPlace>? places,
    ({ServerPlace place, Proxy node})? picked,
    List<Override> overrides = const [],
  }) => ProviderContainer(
    overrides: [
      coreHandlerProvider.overrideWithValue(CoreController.scoped(_Core())),
      siteRuleKeeperProvider.overrideWith((_) => kept),
      currentProfileIdProvider.overrideWithBuild((_, _) => _id),
      profilesProvider.overrideWith(
        () => TestProfiles([_profile(_id, 'Main'), _profile(7, 'Other')]),
      ),
      serverPlacesProvider.overrideWithValue(
        places ?? gatherPlaces(const [_tokyo, _tokyoHy2, _seoul]),
      ),
      selectedPlaceProvider.overrideWithValue(picked),
      setupActionProvider.overrideWith(_Setup.new),
      ...overrides,
    ],
  );

  setUp(() {
    kept = MemorySiteRules();
    container = containerOf();
  });

  tearDown(() => container.dispose());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> show(
    WidgetTester tester, {
    Widget page = const SiteRulesView(),
    Size size = _desktop,
    SiteRules rules = const SiteRules(),
    Map<int, SiteRuleState> states = const {},
    bool running = false,
    Locale locale = const Locale('en'),
    double textScale = 1,
  }) async {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    loadAppLocalizations(locale);
    globalState.container = container;
    kept.rules = rules;
    container.read(viewSizeProvider.notifier).value = size;
    await container.read(siteRuleListProvider.notifier).load();
    container
        .read(siteRuleStatesProvider.notifier)
        .take(SitePlan(states: states));
    if (running) container.read(runTimeProvider.notifier).value = 1;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(locale: locale, child: page),
      ),
    );
    await settle(tester);
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 6));
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(EditableText), text);
    await tester.pump();
  }

  Future<void> choose(WidgetTester tester, String label) async {
    final target = find.text(label).first;
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await tester.pump();
  }

  Finder row(String site) => find.ancestor(
    of: find.text(site),
    matching: find.byType(DecorationListItem),
  );

  List<String> sites(WidgetTester tester) => [
    for (final row in tester.widgetList<SiteRuleRow>(find.byType(SiteRuleRow)))
      row.rule.site,
  ];

  for (final (width, size) in [('phone', _phone), ('desktop', _desktop)]) {
    group('on a $width', () {
      testWidgets('without rules, says where sites go', (tester) async {
        await show(tester, size: size);
        expect(find.text('No rules yet'), findsOneWidget);
        expect(find.text('Recently opened sites'), findsNothing);
        await leave(tester);
      });

      testWidgets('a pasted address becomes a rule at a tap', (tester) async {
        await show(tester, size: size);
        await type(tester, 'https://www.example.com/a?b=1');
        expect(find.text('No rules yet'), findsNothing);
        expect(find.text('example.com'), findsOneWidget);

        await choose(tester, '首尔');
        expect(sites(tester), ['example.com']);
        expect(
          rules().rules.single.target,
          const SiteTarget('首尔 Naive', profile: _id),
        );
        expect(
          tester
              .widget<EditableText>(find.byType(EditableText))
              .controller
              .text,
          isEmpty,
        );
        await settle(tester);
        expect(find.text('example.com now goes through 首尔'), findsOneWidget);
        await tester.tap(find.text('Undo'));
        await settle(tester);
        expect(rules().rules, isEmpty);
        expect(find.text('No rules yet'), findsOneWidget);
        await leave(tester);
      });

      testWidgets('two taps in the log make a rule', (tester) async {
        container
            .read(requestsProvider.notifier)
            .addRequest(_request(1, 'www.example.com'));
        await show(
          tester,
          size: size,
          page: RequestLogView(
            segments: const SizedBox(),
            connectionsReader: () async => const [],
          ),
        );
        await rightClick(tester, row('www.example.com'));
        await settle(tester);
        await tester.tap(find.text('Set a site rule'));
        await settle(tester);
        await tester.tap(find.text('首尔'));
        await tester.pump();
        expect(rules().rules.single.site, 'example.com');
        expect(rules().rules.single.target?.name, '首尔 Naive');
        await settle(tester);
        expect(find.byType(RuleTargets), findsNothing);
        await leave(tester);
      });
    });
  }

  group('an address is turned down', () {
    for (final (text, reason) in [
      ('not a site', "doesn't look like a web address"),
      ('com', 'com is too broad'),
      ('router.local', 'LAN allowlist'),
      ('192.168.1.1', 'LAN allowlist'),
    ]) {
      testWidgets('$text, once typing pauses', (tester) async {
        await show(tester);
        await type(tester, text);
        expect(find.textContaining(reason), findsNothing);
        await tester.pump(const Duration(milliseconds: 601));
        expect(find.textContaining(reason), findsOneWidget);
        expect(find.byType(RuleTargets), findsNothing);
        await leave(tester);
      });
    }

    testWidgets('at once by Enter, until it is typed on', (tester) async {
      await show(tester);
      await type(tester, 'exam');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(find.textContaining("doesn't look like"), findsOneWidget);
      await type(tester, 'example.com');
      expect(find.textContaining("doesn't look like"), findsNothing);
      expect(find.byType(RuleTargets), findsOneWidget);
      await leave(tester);
    });

    testWidgets('a local one leads to where those are kept', (tester) async {
      await show(tester);
      await type(tester, 'router.local');
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.textContaining('LAN allowlist'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(GeneralView), findsOneWidget);
      await leave(tester);
    });
  });

  group('direct', () {
    testWidgets('keeps the address given, the others the whole site', (
      tester,
    ) async {
      await show(tester);
      await type(tester, 'shop.example.com');
      const told = 'Only shop.example.com goes direct';
      expect(find.textContaining('$told\n'), findsOneWidget);
      await choose(tester, 'Direct');
      expect(rules().rules.single.site, 'shop.example.com');
      expect(rules().rules.single.exact, isTrue);
      await settle(tester);
      expect(find.text(told), findsOneWidget);
      expect(
        find.descendant(
          of: row('shop.example.com'),
          matching: find.text('Direct · Only this one'),
        ),
        findsOneWidget,
      );

      await type(tester, 'shop.example.com');
      await tester.tap(find.text('With its subsites').first);
      await tester.pump();
      expect(find.textContaining('$told\n'), findsNothing);
      await choose(tester, 'Direct');
      await settle(tester);
      expect(find.text('example.com now goes direct'), findsOneWidget);
      expect(rules().rules.map((rule) => (rule.site, rule.exact)), [
        ('example.com', false),
      ]);
      await leave(tester);
    });

    testWidgets('takes the www of a domain along and says so', (tester) async {
      await show(tester);
      await type(tester, 'example.com');
      const told = 'Only example.com (with www) goes direct';
      expect(find.textContaining('$told\n'), findsOneWidget);
      await choose(tester, 'Direct');
      await settle(tester);
      expect(find.text(told), findsOneWidget);
      expect(
        find.descendant(
          of: row('example.com'),
          matching: find.text('Direct · Only this one (with www)'),
        ),
        findsOneWidget,
      );

      await type(tester, 'www.example.com');
      expect(find.byType(SelectionCheck), findsOneWidget);
      await choose(tester, 'Block');
      expect(rules().rules.map((rule) => (rule.site, rule.exact, rule.to)), [
        ('example.com', true, SiteRoute.block),
      ]);
      await leave(tester);
    });

    testWidgets('gives way once all its sites go elsewhere', (tester) async {
      await show(
        tester,
        rules: const SiteRules(
          rules: [
            SiteRule(
              id: 1,
              site: 'shop.example.com',
              exact: true,
              to: SiteRoute.direct,
            ),
            SiteRule(id: 2, site: 'other.example.com', to: SiteRoute.direct),
          ],
        ),
      );
      await type(tester, 'shop.example.com');
      await tester.tap(find.text('With its subsites').first);
      await tester.pump();
      await choose(tester, 'Server on Home');
      expect(rules().rules.map((rule) => (rule.site, rule.to)), [
        ('other.example.com', SiteRoute.direct),
        ('example.com', SiteRoute.home),
      ]);
      await settle(tester);
      await tester.tap(find.text('Undo'));
      await settle(tester);
      expect(rules().rules.map((rule) => rule.id), [1, 2]);
      await leave(tester);
    });

    for (final (address, reason) in [
      ('claude.ai', 'It checks your real IP'),
      ('a.pages.dev', null),
    ]) {
      testWidgets('is ${reason == null ? 'offered' : 'refused'} to $address', (
        tester,
      ) async {
        await show(tester);
        await type(tester, address);
        await tester.ensureVisible(find.text('Direct'));
        await tester.tap(find.text('Direct'));
        await tester.pump();
        expect(rules().rules, reason == null ? hasLength(1) : isEmpty);
        if (reason != null) expect(find.textContaining(reason), findsOneWidget);
        await leave(tester);
      });
    }

    testWidgets('is refused to all sites of a shared host', (tester) async {
      await show(tester);
      await type(tester, 'github.io');
      const reason = "Many other people's sites live here";
      expect(find.textContaining(reason), findsNothing);
      await tester.tap(find.text('Only this one'));
      await tester.pump();
      await tester.tap(find.text('With its subsites'));
      await tester.pump();
      expect(find.textContaining(reason), findsOneWidget);
      await tester.tap(find.text('Direct'));
      await tester.pump();
      expect(rules().rules, isEmpty);
      await leave(tester);
    });

    testWidgets('is not there for an IP address', (tester) async {
      await show(tester);
      await type(tester, '203.0.113.7');
      expect(find.byType(RuleTargets), findsOneWidget);
      expect(find.text('Direct'), findsNothing);
      expect(find.text('With its subsites'), findsNothing);
      await choose(tester, 'Block');
      expect(rules().rules.single.site, '203.0.113.7');
      await leave(tester);
    });
  });

  testWidgets('a server keeps the protocol picked on Home', (tester) async {
    container.dispose();
    final places = gatherPlaces(const [_tokyo, _tokyoHy2, _seoul]);
    container = containerOf(
      picked: (place: places.first, node: places.first.nodeNamed('东京 hy2')!),
    );
    await show(tester);
    await type(tester, 'example.com');
    await choose(tester, '东京');
    expect(rules().rules.single.target?.name, '东京 hy2');
    await leave(tester);
  });

  testWidgets('without servers, only direct and block are left', (
    tester,
  ) async {
    container.dispose();
    container = containerOf(places: const []);
    await show(tester);
    await type(tester, 'example.com');
    expect(find.textContaining('Add a server first'), findsOneWidget);
    expect(find.text('Server on Home'), findsNothing);
    expect(find.text('Direct'), findsOneWidget);
    expect(find.text('Block'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a screen reader can pick a server', (tester) async {
    final semantics = tester.ensureSemantics();
    await show(tester);
    await type(tester, 'example.com');
    await tester.ensureVisible(find.text('首尔'));
    await tester.pump();
    tester.semantics.tap(find.semantics.byLabel('首尔'));
    await tester.pump();
    expect(rules().rules.single.target?.name, '首尔 Naive');
    await leave(tester);
    semantics.dispose();
  });

  testWidgets('a press on a rule changes or removes it', (tester) async {
    await show(
      tester,
      rules: const SiteRules(
        rules: [SiteRule(id: 1, site: 'example.com', to: SiteRoute.home)],
      ),
      states: {1: _state(SiteRuleStatus.active)},
    );
    await tester.tap(row('example.com'));
    await settle(tester);
    expect(find.byType(SelectionCheck), findsOneWidget);
    await tester.tap(find.text('Block'));
    await settle(tester);
    expect(rules().rules.single.to, SiteRoute.block);
    expect(find.byType(RuleTargets), findsNothing);

    await tester.tap(row('example.com').first);
    await settle(tester);
    await tester.tap(find.text('Remove this rule'));
    await settle(tester);
    expect(rules().rules, isEmpty);
    expect(find.text('Undo'), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a rule can be removed from its menu', (tester) async {
    await show(
      tester,
      rules: const SiteRules(
        rules: [SiteRule(id: 1, site: 'example.com', to: SiteRoute.home)],
      ),
    );
    await rightClick(tester, row('example.com'));
    await settle(tester);
    await tester.tap(find.text('Remove this rule'));
    await settle(tester);
    expect(rules().rules, isEmpty);
    await leave(tester);
  });

  group('a rule tells', () {
    const server = SiteRule(
      id: 1,
      site: 'example.com',
      to: SiteRoute.server,
      target: SiteTarget('东京 Naive', profile: _id),
    );
    for (final (name, rule, status, text) in [
      ('a lost server', server, SiteRuleStatus.serverGone, 'blocked for now'),
      (
        'a lost old one',
        server,
        SiteRuleStatus.followsHome,
        'follows Home for now',
      ),
      (
        'a default',
        server,
        SiteRuleStatus.followsDefault,
        'Tap to always use “东京”',
      ),
      (
        'a closed way',
        server,
        SiteRuleStatus.onlyDirect,
        'really a direct connection',
      ),
      (
        'a direct to confirm',
        const SiteRule(id: 1, site: 'example.com', to: SiteRoute.direct),
        SiteRuleStatus.needsConfirm,
        'Goes direct once you confirm',
      ),
      (
        'one that checks the address',
        const SiteRule(id: 1, site: 'claude.ai', to: SiteRoute.direct),
        SiteRuleStatus.directRefused,
        'checks your real IP, so',
      ),
      (
        'its profile',
        const SiteRule(
          id: 1,
          site: 'example.com',
          to: SiteRoute.home,
          scope: SiteScope.only({7}),
        ),
        SiteRuleStatus.elsewhere,
        'Other',
      ),
    ]) {
      testWidgets(name, (tester) async {
        final semantics = tester.ensureSemantics();
        await show(
          tester,
          size: _phone,
          rules: SiteRules(rules: [rule]),
          states: {1: _state(status)},
          running: true,
        );
        final label = tester.getSemantics(find.text(rule.site)).label;
        expect(label, contains(rule.site));
        expect(label, contains(text));
        await leave(tester);
        semantics.dispose();
      });
    }

    testWidgets('whether it was used, and by what it went', (tester) async {
      final semantics = tester.ensureSemantics();
      await show(
        tester,
        rules: const SiteRules(rules: [server]),
        states: {1: _state(SiteRuleStatus.active, server: '东京 Naive')},
      );
      String label() => tester.getSemantics(find.text('example.com')).label;
      expect(label(), contains('Takes effect once connected'));

      container.read(runTimeProvider.notifier).value = 1;
      await tester.pump();
      expect(label(), contains('Not used yet'));

      final hits = container.read(siteRuleHitsProvider);
      hits.add(_request(1, 'www.example.com'));
      await tester.pump(const Duration(seconds: 1));
      expect(label(), contains('Used once'));
      hits.add(_request(2, 'www.example.com', by: '首尔 Naive'));
      await tester.pump(const Duration(seconds: 1));
      expect(label(), contains('Just went through 首尔'));
      hits.add(_request(3, 'www.example.com', by: 'REJECT'));
      await tester.pump(const Duration(seconds: 1));
      expect(label(), contains('Used 3 times'));
      await leave(tester);
      semantics.dispose();
    });

    testWidgets('a direct one is confirmed at its end', (tester) async {
      await show(
        tester,
        rules: const SiteRules(
          rules: [
            SiteRule(
              id: 1,
              site: 'example.com',
              to: SiteRoute.direct,
              confirmed: false,
            ),
          ],
        ),
        states: {1: _state(SiteRuleStatus.needsConfirm)},
      );
      await tester.tap(find.text('Confirm'));
      await tester.pump();
      expect(rules().rules.single.confirmed, isTrue);
      await leave(tester);
    });
  });

  group('a site is shown in full and nothing runs over', () {
    const sites = [
      'mybank3.online.citi.com',
      'pbsz.ebank.cmbchina.com',
      'jd.com',
    ];
    for (final locale in AppLocalizations.supportedLocales) {
      for (final textScale in [1.0, maxTextScale]) {
        testWidgets('in $locale at $textScale', (tester) async {
          final hits = container.read(siteRuleHitsProvider);
          for (final (size, running) in [
            (const Size(360, 3000), false),
            (const Size(360, 3000), true),
            (const Size(1100, 3000), true),
          ]) {
            await show(
              tester,
              size: size,
              locale: locale,
              textScale: textScale,
              rules: SiteRules(
                rules: [
                  for (final (index, site) in sites.indexed) ...[
                    SiteRule(
                      id: index * 2 + 1,
                      site: site,
                      exact: true,
                      to: SiteRoute.direct,
                      confirmed: false,
                    ),
                    SiteRule(
                      id: index * 2 + 2,
                      site: 'www.$site',
                      exact: true,
                      to: SiteRoute.home,
                    ),
                  ],
                ],
              ),
              states: {
                for (var id = 1; id <= sites.length * 2; id++)
                  id: _state(
                    id.isOdd
                        ? SiteRuleStatus.needsConfirm
                        : SiteRuleStatus.active,
                  ),
              },
              running: running,
            );
            hits.add(_request(1, 'www.${sites.first}'));
            await tester.pump(const Duration(seconds: 1));
            for (final site in sites) {
              for (final name in [site, 'www.$site']) {
                final paragraph = tester.renderObject<RenderParagraph>(
                  find.text(name),
                );
                expect(paragraph.didExceedMaxLines, isFalse, reason: name);
                expect(paragraph.maxLines, isNull);
                expect(
                  tester.getRect(find.text(name)).right,
                  lessThanOrEqualTo(size.width),
                );
              }
            }
            await leave(tester);
            container.read(runTimeProvider.notifier).value = null;
          }
        });
      }
    }
  });

  testWidgets('a server that leaves while the page is open is told', (
    tester,
  ) async {
    await show(
      tester,
      rules: const SiteRules(
        rules: [
          SiteRule(
            id: 1,
            site: 'example.com',
            to: SiteRoute.server,
            target: SiteTarget('东京 Naive', profile: _id),
          ),
        ],
      ),
      states: {1: _state(SiteRuleStatus.active, server: '东京 Naive')},
      running: true,
    );
    expect(find.text('Not used yet'), findsOneWidget);
    container
        .read(siteRuleStatesProvider.notifier)
        .take(SitePlan(states: {1: _state(SiteRuleStatus.serverGone)}));
    await tester.pump();
    expect(find.text('Not used yet'), findsNothing);
    expect(
      tester.widget<Text>(find.textContaining('blocked for now')).style?.color,
      tester.element(find.byType(SiteRulesView)).colorScheme.error,
    );
    await leave(tester);
  });

  testWidgets('what needs a look comes first, then the newest', (tester) async {
    await show(
      tester,
      rules: const SiteRules(
        rules: [
          SiteRule(id: 1, site: 'old.test', to: SiteRoute.home),
          SiteRule(id: 2, site: 'lost.test', to: SiteRoute.home),
          SiteRule(id: 3, site: 'new.test', to: SiteRoute.home),
        ],
      ),
      states: {2: _state(SiteRuleStatus.serverGone)},
    );
    expect(sites(tester), ['lost.test', 'new.test', 'old.test']);
    await leave(tester);
  });

  testWidgets('many rules are searched by what is typed', (tester) async {
    await show(
      tester,
      rules: SiteRules(
        rules: [
          for (var id = 1; id <= 13; id++)
            SiteRule(id: id, site: 'site-$id.test', to: SiteRoute.home),
        ],
      ),
    );
    expect(sites(tester).first, 'site-13.test');
    const refusal = "doesn't look like";
    await type(tester, 'site-4');
    expect(sites(tester).first, 'site-4.test');
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining(refusal), findsNothing);
    await type(tester, 'site-44');
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining(refusal), findsOneWidget);
    await leave(tester);
  });

  testWidgets('sites opened lately are offered once each', (tester) async {
    final log = container.read(requestsProvider.notifier);
    for (final (id, host) in [
      'a.example.com',
      '192.168.1.1',
      'b.example.com',
      '',
      'docs.python.org',
      for (var id = 0; id < 9; id++) 'www.site-$id.test',
    ].indexed) {
      log.addRequest(_request(id, host));
    }
    await show(tester);
    List<String> offered() => [
      for (final chip in tester.widgetList<Chip>(find.byType(Chip))) chip.label,
    ];
    expect(offered(), [for (var id = 8; id > 0; id--) 'site-$id.test']);
    await tester.tap(find.text('site-8.test'));
    await tester.pump();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).controller.text,
      'www.site-8.test',
    );
    expect(find.byType(RuleTargets), findsOneWidget);
    expect(find.byType(Chip), findsNothing);
    await leave(tester);
  });

  testWidgets('rules of an older version can only be deleted', (tester) async {
    await show(
      tester,
      rules: const SiteRules(
        frozen: [
          FrozenRule(
            id: 1,
            head: 'PROCESS-NAME,game',
            to: SiteRoute.server,
            target: SiteTarget('东京 Naive', profile: _id),
          ),
          FrozenRule(id: 4, head: 'DSCP,46', to: SiteRoute.block),
        ],
        dropped: [
          DroppedRule(id: 2, line: 'GEOSITE,ads,REJECT'),
          DroppedRule(id: 3, line: 'AND,((A))'),
        ],
      ),
      states: {
        1: _state(SiteRuleStatus.followsHome),
        4: _state(SiteRuleStatus.unsupported),
      },
    );
    expect(find.text('No rules yet'), findsNothing);
    expect(
      find.descendant(
        of: row('DSCP,46,REJECT'),
        matching: find.textContaining("doesn't support them"),
      ),
      findsOneWidget,
    );
    expect(find.text('PROCESS-NAME,game,东京 Naive'), findsOneWidget);
    expect(find.textContaining('东京 Naive'), findsNWidgets(2));
    await tester.tap(
      find.descendant(
        of: row('PROCESS-NAME,game,东京 Naive'),
        matching: find.byType(IconButton),
      ),
    );
    await tester.pump();
    expect(rules().frozen.single.id, 4);
    await tester.tap(find.text('Delete all'));
    await tester.pump();
    expect(rules().dropped, isEmpty);
    await settle(tester);
    await tester.tap(find.text('Undo'));
    await settle(tester);
    expect(rules().dropped, hasLength(2));
    await leave(tester);
  });

  for (final guarded in [false, true]) {
    testWidgets('a script held back is ${guarded ? 'kept quiet' : 'told'} '
        '${guarded ? 'while the tunnel guards' : 'without the tunnel'}', (
      tester,
    ) async {
      container.dispose();
      container = containerOf(
        overrides: [
          authorizedTunEnableProvider.overrideWithValue(
            guarded
                ? TunAuthorizationState.authorized
                : TunAuthorizationState.unauthorized,
          ),
        ],
      );
      await show(
        tester,
        rules: const SiteRules(scripts: [HeldScript(_id), HeldScript(404)]),
      );
      final release = find.text("Use the subscription's own rules");
      expect(release, guarded ? findsNothing : findsOneWidget);
      if (!guarded) {
        await tester.tap(release);
        await tester.pump();
        expect(release, findsNothing);
        expect(rules().scripts.first.released, isTrue);
      }
      await leave(tester);
    });
  }

  testWidgets('the settings lead to them', (tester) async {
    await show(tester, page: const ToolsView());
    await tester.tap(find.text('Site rules'));
    await settle(tester);
    expect(find.byType(SiteRulesView), findsOneWidget);
    await leave(tester);
  });

  testWidgets('a file that could not be read is said', (tester) async {
    kept = _Kept(damaged: true, lostBlock: true);
    await show(tester);
    expect(find.textContaining('is damaged'), findsOneWidget);
    expect(find.textContaining('are no longer listed'), findsOneWidget);
    expect(find.textContaining('Please check'), findsNothing);
    expect(find.text('No rules yet'), findsOneWidget);
    await leave(tester);
  });
}

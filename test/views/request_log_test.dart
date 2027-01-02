import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/features/features.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/usage.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/server_places.dart';
import 'package:fl_clash/providers/usage.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/usage/request_log.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/context_menu.dart';
import '../helpers/glyph_finders.dart';
import '../helpers/keep_alive.dart';
import '../helpers/test_app.dart';

class _Core extends Mock implements CoreHandlerInterface {}

final _opened = DateTime(2026, 12, 30, 9);

TrackerInfo _request(
  int id, {
  String? host,
  String ip = '192.0.2.1',
  String process = 'curl',
  String rule = 'MATCH',
  bool isOpen = true,
}) => TrackerInfo(
  id: '$id',
  start: _opened.add(Duration(seconds: id)),
  closedAt: isOpen ? null : _opened.add(const Duration(hours: 1)),
  metadata: Metadata(
    network: 'tcp',
    host: host ?? 'site-$id.test',
    destinationIP: ip,
    destinationPort: '443',
    process: process,
  ),
  chains: const ['Tokyo', 'Myntra'],
  rule: rule,
  rulePayload: '',
);

void main() {
  late _Core core;
  late ProviderContainer container;

  Requests log() => container.read(requestsProvider.notifier);

  setUp(() {
    core = _Core();
    when(() => core.closeConnection(any())).thenAnswer((_) async {});
    container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        serverPlacesProvider.overrideWithValue(const []),
        appSettingProvider.overrideWithBuild((_, _) => const AppSettingProps()),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
  });

  /// Lets a throttled refresh, and what it starts, come to rest.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 500));
  }

  /// The Core goes on reporting every request the log holds open.
  Future<void> show(WidgetTester tester, Iterable<TrackerInfo> requests) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    container.read(viewSizeProvider.notifier).value = const Size(1200, 900);
    requests.forEach(log().addRequest);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: RequestLogView(
            segments: const SizedBox(),
            connectionsReader: () async => [
              for (final request in container.read(requestsProvider).list)
                if (request.isActive) request,
            ],
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
  }

  Finder row(String title) => find.ancestor(
    of: find.text(title),
    matching: find.byType(DecorationListItem),
  );

  Future<List<String>> menuOf(WidgetTester tester, String title) async {
    await rightClick(tester, row(title));
    await tester.pumpAndSettle();
    return [
      for (final item in tester.widget<PopupMenu>(find.byType(PopupMenu)).items)
        item.label,
    ];
  }

  Future<void> choose(WidgetTester tester, String label) async {
    await tester.tap(
      find.descendant(of: find.byType(PopupMenu), matching: find.text(label)),
    );
    await tester.pumpAndSettle();
  }

  List<String> watchClipboard(WidgetTester tester) {
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    return copied;
  }

  group('a row', () {
    testWidgets('offers what its connection allows', (tester) async {
      final copied = watchClipboard(tester);
      await show(tester, [
        _request(1),
        _request(2, host: '', process: '', isOpen: false),
      ]);

      expect(await menuOf(tester, 'site-1.test'), [
        'Set a rule for this site',
        'Close connection',
        'Copy host',
        'Only this app',
      ]);
      await choose(tester, 'Only this app');
      expect(
        container.read(requestsFilterProvider),
        const UsageFilter(app: 'curl'),
      );
      expect(row('192.0.2.1'), findsNothing);

      container.read(requestsFilterProvider.notifier).show(const UsageFilter());
      await settle(tester);
      expect(await menuOf(tester, '192.0.2.1'), [
        'Set a rule for this site',
        'Copy destination',
      ]);
      await choose(tester, 'Copy destination');
      expect(copied, ['192.0.2.1:443']);

      await leave(tester);
    });

    testWidgets('tells its latest traffic, and no speed once it closed', (
      tester,
    ) async {
      await show(tester, [_request(1)]);
      Finder figure(String text) => find.descendant(
        of: row('site-1.test'),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is PlainTextLines &&
              widget.lines.any((line) => line.text == text),
        ),
      );
      expect(figure('0B/s'), findsOneWidget);

      log().updateTraffic({'1': (upload: 1024, download: 2048)});
      await settle(tester);
      expect(figure('3KB'), findsOneWidget);

      log().close(['1']);
      await settle(tester);
      expect(
        tester
            .widget<PlainTextLines>(
              find.descendant(
                of: row('site-1.test'),
                matching: find.byType(PlainTextLines),
              ),
            )
            .lines
            .map((line) => line.text),
        ['3KB'],
      );

      await leave(tester);
    });

    testWidgets('redraws its figures alone as traffic comes', (tester) async {
      await show(tester, [for (var id = 0; id < 5; id++) _request(id)]);
      final rebuilt = <Type>{};
      debugOnRebuildDirtyWidget = (element, _) =>
          rebuilt.add(element.widget.runtimeType);
      addTearDown(() => debugOnRebuildDirtyWidget = null);

      log().updateTraffic({'3': (upload: 5, download: 5)});
      await settle(tester);

      debugOnRebuildDirtyWidget = null;
      expect(rebuilt, contains(TrackerTraffic));
      expect(rebuilt, isNot(contains(DecorationListItem)));
      await leave(tester);
    });

    testWidgets('asks nothing to keep it alive', (tester) async {
      await show(tester, [for (var id = 0; id < 80; id++) _request(id)]);
      await expectRowNeedsNoKeepAlive(tester, row('site-79.test'));
      await leave(tester);
    });

    testWidgets('pressed as the log lets it go still opens', (tester) async {
      await show(tester, [_request(1, isOpen: false)]);
      final center = tester.getCenter(row('site-1.test'));
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 50));
      container.invalidate(requestsProvider);
      await gesture.up();
      await settle(tester);
      expect(
        find.descendant(
          of: find.byType(TrackerInfoHeader),
          matching: find.textContaining('site-1.test', findRichText: true),
        ),
        findsOneWidget,
      );
      await leave(tester);
    });
  });

  group('the list', () {
    double topOf(WidgetTester tester, String title) =>
        tester.getTopLeft(row(title)).dy;

    testWidgets('keeps still away from the newest, and follows on once back', (
      tester,
    ) async {
      await show(tester, [for (var id = 0; id < 60; id++) _request(id)]);
      bool isFollowing() =>
          tester.widget<ScrollToEndBox>(find.byType(ScrollToEndBox)).enable;
      expect(isFollowing(), isTrue);

      await tester.drag(find.byType(ScrollToEndBox), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(isFollowing(), isFalse);
      final top = topOf(tester, 'site-50.test');

      log().addRequest(_request(60));
      await settle(tester);
      expect(topOf(tester, 'site-50.test'), top);

      await tester.drag(find.byType(ScrollToEndBox), const Offset(0, 900));
      await tester.pumpAndSettle();
      expect(isFollowing(), isTrue);
      expect(row('site-60.test'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('lets no row in under a resting pointer', (tester) async {
      await show(tester, [for (var id = 0; id < 5; id++) _request(id)]);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: tester.getCenter(row('site-4.test')));
      await tester.pump();

      log().addRequest(_request(5));
      await settle(tester);
      expect(row('site-5.test'), findsNothing);

      await mouse.moveTo(Offset.zero);
      await settle(tester);
      expect(row('site-5.test'), findsOneWidget);
      await leave(tester);
    }, variant: TargetPlatformVariant.desktop());
  });

  group('the page', () {
    testWidgets('searches by field', (tester) async {
      await show(tester, [
        _request(1, host: 'curl.test', process: 'chrome'),
        _request(2, host: 'other.test'),
      ]);
      await tester.tap(find.byGlyph(AppGlyphs.search));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'host:curl');
      await settle(tester);
      expect(row('curl.test'), findsOneWidget);
      expect(row('other.test'), findsNothing);

      await tester.enterText(find.byType(TextField), 'curl');
      await settle(tester);
      expect(row('other.test'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('closes nothing while nothing is open', (tester) async {
      await show(tester, [_request(1, isOpen: false)]);
      Future<VoidCallback?> offered() async {
        await tester.tap(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byGlyph(AppGlyphs.more),
          ),
        );
        await tester.pumpAndSettle();
        final item = tester
            .widget<PopupMenu>(find.byType(PopupMenu))
            .items
            .singleWhere(
              (item) => item.label == 'Close all active connections',
            );
        await tester.tapAt(const Offset(1, 1));
        await tester.pumpAndSettle();
        return item.onPressed;
      }

      expect(await offered(), isNull);
      log().addRequest(_request(2));
      await settle(tester);
      expect(await offered(), isNotNull);
      await leave(tester);
    });
  });

  group('a detail', () {
    final header = find.byType(TrackerInfoHeader);

    Finder told(String text) => find.descendant(
      of: header,
      matching: find.textContaining(text, findRichText: true),
    );

    testWidgets('closes its connection and goes on once the log forgot it', (
      tester,
    ) async {
      final copied = watchClipboard(tester);
      await show(tester, [_request(1)]);
      await tester.tap(row('site-1.test'));
      await settle(tester);
      expect(told('site-1.test'), findsOneWidget);
      final state = find.descendant(
        of: header,
        matching: find.byWidgetPredicate(
          (widget) => widget is RecordLabel && widget.label == 'Closed',
        ),
      );
      expect(state, findsNothing);

      await tester.tap(
        find.descendant(of: header, matching: find.byGlyph(AppGlyphs.block)),
      );
      verify(() => core.closeConnection('1')).called(1);
      log().close(['1']);
      await settle(tester);
      expect(state, findsOneWidget);
      expect(
        find.descendant(of: header, matching: find.byGlyph(AppGlyphs.block)),
        findsNothing,
      );

      container.invalidate(requestsProvider);
      await settle(tester);
      expect(told('site-1.test'), findsOneWidget);

      await tester.tap(find.byType(DetailMenuButton));
      await tester.pumpAndSettle();
      await choose(tester, 'Copy summary');
      expect(copied.single, contains('site-1.test'));
      expect(copied.single, contains('Myntra → Tokyo'));
      await leave(tester);
    });

    testWidgets('says so where no rule chose the route', (tester) async {
      await show(tester, [_request(1, rule: '')]);
      await tester.tap(row('site-1.test'));
      await settle(tester);
      expect(find.text('No rule'), findsOneWidget);
      await leave(tester);
    });
  });
}

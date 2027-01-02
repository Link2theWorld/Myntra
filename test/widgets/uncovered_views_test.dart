import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/about.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../helpers/glyph_finders.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _PendingAdapter implements HttpClientAdapter {
  final response = Completer<ResponseBody>();
  int requests = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests++;
    return response.future;
  }

  @override
  void close({bool force = false}) {}
}

ProviderContainer _containerFor(
  WidgetTester tester, {
  List<Override> overrides = const [],
  List<Profile>? profiles,
  Size size = const Size(1400, 1000),
}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer(
    overrides: [
      profilesProvider.overrideWith(
        profiles == null ? TestProfiles.new : () => TestProfiles(profiles),
      ),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  globalState.container = container;
  container.read(viewSizeProvider.notifier).update((_) => size);
  return container;
}

void main() {
  setUpAll(() {
    // AboutView reads globalState.packageInfo, which only the real app bootstrap
    // populates.
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: '0.0.0',
      buildNumber: '1',
    );
  });

  testWidgets('about view names the core it runs on', (tester) async {
    final concord = CoreController.concord('not-launched');
    addTearDown(concord.close);
    final container = _containerFor(
      tester,
      overrides: [coreHandlerProvider.overrideWithValue(concord)],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: AboutView()),
      ),
    );
    await tester.pump();

    final l10n = currentAppLocalizations;
    expect(find.text(l10n.desc('Mynthe')), findsOneWidget);
    expect(find.text('github.com/Link2theWorld/mynthe'), findsOneWidget);
    expect(find.textContaining('mihomo'), findsNothing);
  });

  testWidgets('about view renders version and link sections', (tester) async {
    final container = _containerFor(tester);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: AboutView()),
      ),
    );
    await tester.pump();

    expect(find.byType(AboutView), findsOneWidget);
    expect(find.text(currentAppLocalizations.desc('mihomo')), findsOneWidget);
    expect(find.text('github.com/MetaCubeX/mihomo'), findsOneWidget);
    final hero = find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == '_AboutHero',
    );
    expect(
      tester.getRect(hero).top,
      tester.getRect(find.byType(AppBar)).bottom + 12,
    );
    expect(tester.takeException(), null);

    final scrollables = find.byType(Scrollable);
    if (scrollables.evaluate().isNotEmpty) {
      for (var index = 0; index < 4; index++) {
        await tester.drag(scrollables.first, const Offset(0, -400));
        await tester.pump();
      }
    }
    expect(tester.takeException(), null);
  });

  testWidgets('about view sets updates between the hero and more', (
    tester,
  ) async {
    final container = _containerFor(tester, size: const Size(1400, 2000));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: AboutView()),
      ),
    );
    await tester.pump();
    final l10n = currentAppLocalizations;
    final hero = find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == '_AboutHero',
    );
    final update = tester.getRect(find.widgetWithText(ListHeader, l10n.update));
    expect(update.top, greaterThan(tester.getRect(hero).bottom));
    expect(
      update.bottom,
      lessThan(tester.getRect(find.text(l10n.autoUpdate)).top),
    );
    expect(
      tester.getRect(find.text(l10n.autoUpdate)).top,
      lessThan(tester.getRect(find.text(l10n.updateChannel)).top),
    );
    expect(
      tester.getRect(find.text(l10n.updateChannel)).bottom,
      lessThan(tester.getRect(find.widgetWithText(ListHeader, l10n.more)).top),
    );
    expect(find.byGlyph(AppGlyphs.autoCheckUpdate), findsOneWidget);
    expect(find.byGlyph(AppGlyphs.updateChannel), findsOneWidget);
    final titleStart = tester.getRect(find.text(l10n.project)).left;
    expect(tester.getRect(find.text(l10n.autoUpdate)).left, titleStart);
    expect(tester.getRect(find.text(l10n.updateChannel)).left, titleStart);
    final linkRowHeight = tester
        .getSize(find.widgetWithText(ListItem, l10n.project))
        .height;
    expect(tester.getSize(find.byType(ConfigToggleItem)).height, linkRowHeight);
    expect(
      tester.getSize(find.byType(ConfigOptionsItem<UpdateChannel>)).height,
      linkRowHeight,
    );

    expect(container.read(appSettingProvider).autoUpdate, isTrue);
    await tester.tap(
      find.descendant(
        of: find.widgetWithText(ListItem, l10n.autoUpdate),
        matching: find.byType(Switch),
      ),
    );
    await tester.pumpAndSettle();
    expect(container.read(appSettingProvider).autoUpdate, isFalse);

    expect(
      container.read(appSettingProvider).updateChannel,
      UpdateChannel.stable,
    );
    await tester.tap(find.text(l10n.updateChannel));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.updateChannelPre));
    await tester.pumpAndSettle();
    expect(container.read(appSettingProvider).updateChannel, UpdateChannel.pre);
    expect(find.text(l10n.updateChannelPre), findsOneWidget);
    expect(tester.takeException(), null);
  });

  testWidgets('about view shows progress while checking for updates', (
    tester,
  ) async {
    final container = _containerFor(tester);
    final originalAdapter = request.dio.httpClientAdapter;
    addTearDown(() => request.dio.httpClientAdapter = originalAdapter);
    final adapter = _PendingAdapter();
    request.dio.httpClientAdapter = adapter;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: AboutView()),
      ),
    );
    await tester.pump();
    expect(tester.widget<LoadingBar>(find.byType(LoadingBar)).active, isFalse);

    await tester.tap(find.text('Check for updates'));
    await tester.pump();
    expect(tester.widget<LoadingBar>(find.byType(LoadingBar)).active, isTrue);

    await tester.tap(find.text('Check for updates'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(adapter.requests, 1);

    adapter.response.complete(
      ResponseBody.fromString(
        jsonEncode({'tag_name': 'v0.0.0'}),
        200,
        headers: {
          Headers.contentTypeHeader: [Headers.jsonContentType],
        },
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(tester.widget<LoadingBar>(find.byType(LoadingBar)).active, isFalse);
    expect(find.text('The app is already up to date'), findsOneWidget);
    expect(tester.takeException(), null);
  });
}

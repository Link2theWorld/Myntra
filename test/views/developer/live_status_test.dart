import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/developer/live_status.dart';
import 'package:fl_clash/views/developer/live_status_deck.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../helpers/host_scaffold.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

final _profile = Profile.normal(label: 'My subscription');
const _openerKey = Key('opener');

class _Opener extends StatelessWidget {
  const _Opener({required this.separateCore});

  final bool separateCore;

  void _open(BuildContext context) {
    final navigator = Navigator.of(context);
    final box = context.findRenderObject()! as RenderBox;
    final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
    navigator.push(
      LiveStatusRoute(
        anchor: box.localToGlobal(Offset.zero, ancestor: overlay) & box.size,
        separateCore: separateCore,
        barrierColor: context.colorScheme.alertScrim,
        barrierLabel: 'Close',
      ),
    );
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 44,
    child: TextButton(
      key: _openerKey,
      onPressed: () => _open(context),
      child: const SizedBox.shrink(),
    ),
  );
}

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([_profile])),
      ],
    );
    globalState.container = container;
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: '0.9.3',
      buildNumber: '1',
    );
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
  });

  tearDown(() => container.dispose());

  // A starting core spins, so the deck never settles on its own.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> pumpButton(
    WidgetTester tester, {
    bool separateCore = false,
    Size size = const Size(800, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          locale: const Locale('en'),
          child: HostScaffold(
            body: Padding(
              padding: const EdgeInsets.only(left: 400, top: 40),
              child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  height: 44,
                  child: _Opener(separateCore: separateCore),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.byKey(_openerKey));
    await settle(tester);
  }

  Finder front(String text) => find.text(text).hitTestable();

  testWidgets('opens the deck on the top status and steps through it', (
    tester,
  ) async {
    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    container.read(updateDownloadStateProvider.notifier).value =
        const UpdateDownloading('v0.9.4', received: 25, total: 100);
    await pumpButton(tester);
    await open(tester);

    expect(front('Restart core'), findsOneWidget);
    expect(front('Cancel'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);

    expect(front('Cancel'), findsOneWidget);
    expect(front('Restart core'), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);

    expect(front('Restart core'), findsOneWidget);
  });

  testWidgets('steps round from either end of the deck', (tester) async {
    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    container.read(updateDownloadStateProvider.notifier).value =
        const UpdateDownloading('v0.9.4', received: 25, total: 100);
    await pumpButton(tester);
    await open(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await settle(tester);

    expect(front('Cancel'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);

    expect(front('Cancel'), findsOneWidget);
    expect(front('Restart core'), findsNothing);
  });

  testWidgets('a card stepped past drops into the rear from behind it', (
    tester,
  ) async {
    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    container.read(updateDownloadStateProvider.notifier).value =
        const UpdateDownloading('v0.9.4', received: 25, total: 100);
    await pumpButton(tester);
    await open(tester);
    final card = find.byKey(const ValueKey<Object>(CoreLiveStatus)).last;
    Offset topOf() => tester.getTopLeft(find.text('Core stopped').last);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final arriving = topOf();
    await settle(tester);

    expect(card, findsOneWidget);
    expect(arriving.dy, lessThan(topOf().dy));
  });

  testWidgets('a drag down brings the next card forward', (tester) async {
    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    container.read(updateDownloadStateProvider.notifier).value =
        const UpdateDownloading('v0.9.4', received: 25, total: 100);
    await pumpButton(tester);
    await open(tester);

    await tester.drag(find.text('Core stopped').last, const Offset(0, 120));
    await settle(tester);

    expect(front('Cancel'), findsOneWidget);
  });

  testWidgets('keeps the shown card as the statuses change under it', (
    tester,
  ) async {
    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    container.read(updateDownloadStateProvider.notifier).value =
        const UpdateDownloading('v0.9.4', received: 25, total: 100);
    await pumpButton(tester);
    await open(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await settle(tester);

    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await settle(tester);

    expect(front('Cancel'), findsOneWidget);

    container.read(updateDownloadStateProvider.notifier).value =
        const UpdateReady('v0.9.4', '/tmp/update');
    await settle(tester);

    expect(front('Install update'), findsOneWidget);
    expect(find.text('0.9.3'), findsOneWidget);
  });

  testWidgets('cancels a download from its card', (tester) async {
    container.read(updateDownloadStateProvider.notifier).value =
        const UpdateDownloading('v0.9.4', received: 25, total: 100);
    await pumpButton(tester);
    await open(tester);

    expect(
      find.text('${25.traffic.show} / ${100.traffic.show}'),
      findsOneWidget,
    );
    await tester.tap(front('Cancel'));
    await settle(tester);

    expect(find.text('Stop downloading the update?'), findsOneWidget);
    expect(front('Stop'), findsOneWidget);

    await tester.tap(front('Cancel'));
    await settle(tester);

    expect(find.text('Stop downloading the update?'), findsNothing);
    expect(front('Cancel'), findsOneWidget);
    expect(front('Stop'), findsNothing);
  });

  testWidgets('fades in a card that arrives behind the shown one', (
    tester,
  ) async {
    container.read(updateDownloadStateProvider.notifier).value =
        const UpdateDownloading('v0.9.4', received: 25, total: 100);
    await pumpButton(tester);
    await open(tester);
    final card = find.byKey(const ValueKey<Object>(CoreLiveStatus)).last;
    double opacityOf() => tester
        .widget<Opacity>(
          find.ancestor(of: card, matching: find.byType(Opacity)).first,
        )
        .opacity;

    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final arriving = opacityOf();
    await settle(tester);

    expect(arriving, greaterThan(0));
    expect(arriving, lessThan(opacityOf()));
    expect(front('Cancel'), findsOneWidget);
  });

  testWidgets('brings the next card up as the shown one goes', (tester) async {
    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    container.read(updateDownloadStateProvider.notifier).value =
        const UpdateDownloading('v0.9.4', received: 25, total: 100);
    await pumpButton(tester);
    await open(tester);
    final core = find.byKey(const ValueKey<Object>(CoreLiveStatus));
    Offset topOf() => tester.getTopLeft(
      find.byKey(const ValueKey<Object>(UpdateStatus)).last,
    );

    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final rising = topOf();

    expect(core, findsWidgets);

    await settle(tester);

    expect(core, findsNothing);
    expect(rising.dy, lessThan(topOf().dy));
    expect(front('Cancel'), findsOneWidget);
  });

  testWidgets('drops a desktop deck under the bar at the right edge', (
    tester,
  ) async {
    container.read(viewSizeProvider.notifier).value = const Size(1200, 900);
    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    await pumpButton(tester, size: const Size(1200, 900));
    final anchor = tester.getRect(find.byKey(_openerKey));
    await open(tester);

    final card = tester.getRect(
      find.byKey(const ValueKey<Object>(CoreLiveStatus)).last,
    );
    expect(card.right, 1200 - 16 - 24);
    expect(card.top, anchor.bottom + 56);
  });

  testWidgets('closes once nothing is left', (tester) async {
    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    await pumpButton(tester);
    await open(tester);

    expect(find.text('The app lost its connection to the core'), findsOne);

    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    await settle(tester);

    expect(find.text('The app lost its connection to the core'), findsNothing);
  });

  testWidgets('a tap outside the deck closes it', (tester) async {
    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    await pumpButton(tester);
    await open(tester);

    await tester.tapAt(const Offset(20, 880));
    await settle(tester);

    expect(find.text('Restart core'), findsNothing);
  });

  testWidgets('centers the front card where an alert sits', (tester) async {
    container.read(coreStatusProvider.notifier).value = CoreStatus.disconnected;
    await pumpButton(tester);
    await open(tester);

    expect(
      tester.getCenter(find.byKey(const ValueKey<Object>(CoreLiveStatus)).last),
      const Offset(400, 450),
    );
  });

  group('a separate core', () {
    testWidgets('running comes last', (tester) async {
      container.read(updateDownloadStateProvider.notifier).value =
          const UpdateDownloading('v0.9.4', received: 25, total: 100);
      await pumpButton(tester, separateCore: true);

      await open(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);

      expect(front('Force restart'), findsOneWidget);
    });

    testWidgets('asks before a force restart', (tester) async {
      await pumpButton(tester, separateCore: true);
      await open(tester);

      await tester.tap(front('Force restart'));
      await settle(tester);

      expect(find.text('Force restart the core?'), findsOneWidget);
      expect(front('Restart'), findsOneWidget);
      expect(
        find.text('Are you sure you want to force restart the core?'),
        findsNothing,
      );
    });

    testWidgets('an open deck shows a fast restart for the minimum', (
      tester,
    ) async {
      final status = container.read(coreStatusProvider.notifier);
      await pumpButton(tester, separateCore: true);
      await open(tester);

      status.value = CoreStatus.connecting;
      await tester.pump();
      status.value = CoreStatus.connected;
      await tester.pump();
      await tester.pump(HeldCoreStatus.minimumStart ~/ 2);

      expect(find.text('Starting core'), findsOneWidget);

      await tester.pump(HeldCoreStatus.minimumStart);
      await settle(tester);

      expect(find.text('Starting core'), findsNothing);
      expect(front('Force restart'), findsOneWidget);
    });

    testWidgets('the stopped card says why the core stopped', (tester) async {
      container.read(coreStatusProvider.notifier).value =
          CoreStatus.disconnected;
      container.read(coreStopReasonProvider.notifier).value =
          'The core could not be launched';
      await pumpButton(tester, separateCore: true);

      await open(tester);

      expect(front('The core could not be launched'), findsOneWidget);
      expect(
        find.text('The app lost its connection to the core'),
        findsNothing,
      );
    });
  });
}

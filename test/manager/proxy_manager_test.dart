import 'dart:async';

import 'package:fl_clash/common/proxy.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/manager/proxy_manager.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

class _RecordingSystemProxy implements SystemProxy {
  final calls = <String>[];

  @override
  Future<bool> start(
    int port,
    List<String> bypassDomain,
    String? pacScript,
  ) async {
    calls.add('start');
    return true;
  }

  @override
  Future<SystemProxyHold> hold() async => SystemProxyHold.kept;

  @override
  Future<bool> stop() async {
    calls.add('stop');
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer();
    globalState.container = container;
  });

  tearDown(() => container.dispose());

  Future<void> pumpProxyManager(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(
          child: ProxyManager(child: SizedBox(key: Key('child'))),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void enableSystemProxy({required bool running, int mixedPort = 7890}) {
    container.read(networkSettingProvider.notifier).value = const NetworkProps()
        .copyWith(systemProxy: true);
    container.read(patchClashConfigProvider.notifier).value =
        const PatchClashConfig().copyWith(mixedPort: mixedPort);
    container.read(runTimeProvider.notifier).value = running ? 1 : null;
  }

  testWidgets('renders its child unchanged', (tester) async {
    await pumpProxyManager(tester);

    expect(find.byKey(const Key('child')), findsOneWidget);
    expect(tester.takeException(), null);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('platform failures never escape the update chain', (
    tester,
  ) async {
    await pumpProxyManager(tester);

    enableSystemProxy(running: true);
    await tester.pumpAndSettle();

    expect(tester.takeException(), null);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a failed update does not stall later transitions', (
    tester,
  ) async {
    await pumpProxyManager(tester);

    enableSystemProxy(running: true);
    await tester.pump();
    enableSystemProxy(running: true, mixedPort: 7891);
    await tester.pump();
    container.read(runTimeProvider.notifier).value = null;
    await tester.pumpAndSettle();

    expect(container.read(proxyStateProvider).isStart, isFalse);
    expect(tester.takeException(), null);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('a running core reports the mixed port as the proxy target', () {
    container.read(runTimeProvider.notifier).value = 1;
    container.read(networkSettingProvider.notifier).value = const NetworkProps()
        .copyWith(systemProxy: true);
    container.read(patchClashConfigProvider.notifier).value =
        const PatchClashConfig().copyWith(mixedPort: 7892);

    final state = container.read(proxyStateProvider);
    expect(state.isStart, isTrue);
    expect(state.systemProxy, isTrue);
    expect(state.port, 7892);
  });

  test('a protected run leaves the system proxy off until it is not', () async {
    container.read(networkSettingProvider.notifier).value = const NetworkProps(
      systemProxy: true,
    );
    final proxy = _RecordingSystemProxy();
    final queue = SystemProxyQueue(proxy);
    container.listen(
      proxyStateProvider,
      (_, state) => unawaited(queue.apply(state)),
      fireImmediately: true,
    );
    Future<void> settle(GuardState guard) async {
      container.read(coreGuardStateProvider.notifier).value = guard;
      await pumpEventQueue();
    }

    container.read(runTimeProvider.notifier).value = 1;
    await settle(GuardState.off);
    expect(proxy.calls, ['start']);

    await settle(GuardState.protected);
    expect(proxy.calls, ['start', 'stop']);
    expect(container.read(proxyStateProvider).isStart, isTrue);

    for (final lost in [
      GuardState.blocked,
      GuardState.exposed,
      GuardState.off,
    ]) {
      proxy.calls.clear();
      await settle(lost);
      expect(proxy.calls, ['start'], reason: lost.name);
      await settle(GuardState.protected);
      expect(proxy.calls, ['start', 'stop'], reason: lost.name);
    }
    expect(
      container.read(networkSettingProvider).systemProxy,
      isTrue,
      reason: 'the setting is the user\'s',
    );
  });
}

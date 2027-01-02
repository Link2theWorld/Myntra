import 'dart:async';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/plugins/battery.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/battery.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

class _AndroidBatteryOptimizationIgnored extends BatteryOptimizationIgnored {
  @override
  BatteryOptimization? get plugin => BatteryOptimization.instance;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  const methodChannel = MethodChannel('$packageName/battery');
  const eventChannel = EventChannel('$packageName/battery/optimization');
  late ProviderContainer container;
  late List<String> calls;
  late MockStreamHandlerEventSink events;
  late bool listening;

  void answer(Future<Object?> Function(MethodCall call) handler) {
    messenger.setMockMethodCallHandler(methodChannel, (call) {
      calls.add(call.method);
      return handler(call);
    });
  }

  Future<void> watch() async {
    container.listen(batteryOptimizationIgnoredProvider, (_, _) {});
    await pumpEventQueue();
  }

  bool? ignored() => container.read(batteryOptimizationIgnoredProvider).value;

  setUp(() {
    calls = [];
    listening = false;
    messenger.setMockStreamHandler(
      eventChannel,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          listening = true;
          events = sink;
          sink.success(false);
        },
        onCancel: (_) => listening = false,
      ),
    );
    container = ProviderContainer(
      overrides: [
        batteryOptimizationIgnoredProvider.overrideWith(
          _AndroidBatteryOptimizationIgnored.new,
        ),
      ],
    );
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(methodChannel, null);
    messenger.setMockStreamHandler(eventChannel, null);
    container.dispose();
  });

  test('follows the allowlist while watched and stops after', () async {
    await watch();
    expect(ignored(), isFalse);

    events.success(true);
    await pumpEventQueue();
    expect(ignored(), isTrue);

    container.dispose();
    await pumpEventQueue();
    expect(listening, isFalse);
    container = ProviderContainer();
  });

  test(
    'a request waits for the user and the answer comes from the stream',
    () async {
      answer((_) async {
        events.success(true);
        return null;
      });
      await watch();

      await container
          .read(batteryOptimizationIgnoredProvider.notifier)
          .request();
      await pumpEventQueue();

      expect(calls, ['requestIgnoreOptimizations']);
      expect(ignored(), isTrue);
    },
  );

  test('a second tap while the prompt is up asks once', () async {
    final prompt = Completer<Object?>();
    answer((_) => prompt.future);
    await watch();
    final notifier = container.read(
      batteryOptimizationIgnoredProvider.notifier,
    );

    final first = notifier.request();
    await notifier.request();
    prompt.complete();
    await first;

    expect(calls, ['requestIgnoreOptimizations']);
  });

  test('coming back to the app leaves the state to the stream', () async {
    answer((_) async => null);
    await watch();

    container.read(appVisibleProvider.notifier).value = false;
    container.read(appVisibleProvider.notifier).value = true;
    await pumpEventQueue();

    expect(calls, isEmpty);
    expect(ignored(), isFalse);
  });

  test('a platform without the prompt counts as exempt', () async {
    container.dispose();
    container = ProviderContainer();

    await watch();

    expect(ignored(), isTrue);
    expect(listening, isFalse);
  });
}

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

class _Binding extends AutomatedTestWidgetsFlutterBinding
    with SeenWindowBinding {
  static final _Binding instance = _Binding();
}

void main() {
  final binding = _Binding.instance;
  late StreamController<WindowSnapshot> window;
  late List<AppLifecycleState> seen;
  late AppLifecycleListener listener;

  Future<void> engineSays(AppLifecycleState state) async {
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/lifecycle',
      const StringCodec().encodeMessage('$state'),
      (_) {},
    );
  }

  setUpAll(() {
    binding.attachRootWidget(binding.wrapWithDefaultView(const SizedBox()));
  });

  setUp(() async {
    window = StreamController();
    binding.follow(window.stream);
    await engineSays(AppLifecycleState.resumed);
    seen = [];
    listener = AppLifecycleListener(onStateChange: seen.add);
  });

  tearDown(() async {
    listener.dispose();
    await window.close();
  });

  Future<void> windowIs(WindowSnapshot snapshot) async {
    window.add(snapshot);
    await pumpEventQueue();
  }

  const up = WindowSnapshot(visible: true);

  test('a hidden window stops the frames whatever the engine says', () async {
    await windowIs(const WindowSnapshot());
    expect(binding.framesEnabled, isFalse);
    await engineSays(AppLifecycleState.inactive);
    await engineSays(AppLifecycleState.resumed);
    expect(binding.lifecycleState, AppLifecycleState.hidden);
    await windowIs(up);
    expect(binding.framesEnabled, isTrue);
    expect(seen, [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
  });

  test('minimized and behind a locked screen count as hidden', () async {
    for (final unseen in const [
      WindowSnapshot(visible: true, minimized: true),
      WindowSnapshot(visible: true, screenDark: true),
    ]) {
      await windowIs(unseen);
      expect(binding.framesEnabled, isFalse);
      await windowIs(up);
      expect(binding.framesEnabled, isTrue);
    }
  });

  test('what the engine said meanwhile counts once it is shown', () async {
    await windowIs(const WindowSnapshot());
    await engineSays(AppLifecycleState.hidden);
    await windowIs(up);
    expect(binding.lifecycleState, AppLifecycleState.hidden);
    await engineSays(AppLifecycleState.inactive);
    expect(binding.lifecycleState, AppLifecycleState.inactive);
    expect(binding.framesEnabled, isTrue);
  });

  test('the end goes through every state, and a way back exists', () async {
    await engineSays(AppLifecycleState.detached);
    expect(seen, [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    ]);
    await engineSays(AppLifecycleState.inactive);
    expect(seen.skip(4), [
      AppLifecycleState.resumed,
      AppLifecycleState.inactive,
    ]);
  });
}

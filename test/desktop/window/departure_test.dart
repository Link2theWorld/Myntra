import 'dart:async';
import 'dart:io';

import 'package:fl_clash/desktop/proxy/system_proxy.dart';
import 'package:fl_clash/desktop/window/departure.dart';
import 'package:fl_clash/desktop/window/requests.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

const _all = ['save', 'tray', 'proxy', 'window', 'core'];

void main() {
  late _App app;

  setUp(() => app = _App());

  test('leaves in order, and hides even without a tray', () async {
    app.window.hidesByMinimizing = true;
    await app.requests.leave();
    expect(app.done, ['deadline 3', ..._all, 'end']);
    expect(app.window.snapshot.visible, isFalse);
  });

  test('with the network cut off there is more time', () async {
    app.isProtected = true;
    await app.requests.leave();
    expect(app.done.first, 'deadline 10');
  });

  test('a step that fails keeps none of the others from happening', () async {
    for (final step in _all) {
      app = _App()..fails = step;
      await app.requests.leave();
      expect(app.done, [
        'deadline 3',
        for (final other in _all) other == step ? '$step failed' : other,
        'end',
      ]);
    }
  });

  /// The core may take all that is left, and is cut off by the deadline.
  testWidgets('a step that hangs is passed by, and the end comes in time', (
    tester,
  ) async {
    for (final step in _all) {
      for (final isProtected in [false, true]) {
        app = _App()
          ..hangs = step
          ..isProtected = isProtected;
        unawaited(app.requests.leave());
        await tester.pump(Departure.limit);
        expect(app.done, containsAll(_all.where((other) => other != step)));
        expect(app.done.last, step == 'core' ? 'window' : 'end');
        await tester.pump(Departure.protectedLimit);
      }
    }
  });

  testWidgets('all steps that can hang leave time for the core', (
    tester,
  ) async {
    app.hangs = 'all';
    unawaited(app.requests.leave());
    for (int step = 0; step < 26; step++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(app.started.last, 'core');
    await tester.pump(Departure.protectedLimit);
  });

  test('whoever asks later gets the result of the first', () async {
    app.holdsCore = Completer();
    final first = app.window.askToQuit(QuitReason.signal);
    await pumpEventQueue();
    final second = app.window.askToQuit(QuitReason.session);
    final third = app.requests.leave();
    await pumpEventQueue();
    app.holdsCore!.complete();
    expect(await first, isTrue);
    expect(await second, isTrue);
    await third;
    expect(app.done.where(_all.contains), _all);
    expect(app.asked, 0);
  }, skip: Platform.isWindows ? 'the session only saves there' : false);

  test('after all data was deleted nothing is saved', () async {
    await app.departure.saveNothing();
    await app.requests.leave();
    expect(app.done, isNot(contains('save')));
  });

  test('deleting all data waits for what is being saved', () async {
    final held = app.holdsSave = Completer();
    unawaited(app.departure.begin());
    await pumpEventQueue();
    bool isOver = false;
    unawaited(app.departure.saveNothing().then((_) => isOver = true));
    await pumpEventQueue();
    expect(isOver, isFalse);
    held.complete();
    await pumpEventQueue();
    expect(isOver, isTrue);
  });

  group('a request to quit', () {
    test('by the user is asked about once, and may be turned down', () async {
      app.answer = Completer();
      final first = app.window.askToQuit(QuitReason.user);
      await pumpEventQueue();
      final second = app.window.askToQuit(QuitReason.user);
      await pumpEventQueue();
      app.answer!.complete(false);
      expect(await first, isFalse);
      expect(await second, isFalse);
      expect(app.asked, 1);
      expect(app.done, isEmpty);
    });

    test('by the user is answered once everything is done', () async {
      app.holdsCore = Completer();
      bool? answer;
      unawaited(
        app.window.askToQuit(QuitReason.user).then((given) => answer = given),
      );
      await pumpEventQueue();
      expect(app.done.last, 'window');
      expect(answer, isNull);
      app.holdsCore!.complete();
      await pumpEventQueue();
      expect(answer, isTrue);
      expect(app.done.last, 'end');
    });

    test('by an installer keeps the network cut off', () async {
      app.isProtected = true;
      expect(await app.window.askToQuit(QuitReason.installer), isTrue);
      expect(app.asked, 0);
      expect(
        app.done,
        containsAllInOrder(['proxy for an update', 'core for an update']),
      );
      expect(app.window.calls, contains('setLeaving for an update'));
    });

    test('by an installer leaves the system proxy to the next one', () async {
      for (final reason in [QuitReason.installer, QuitReason.signal]) {
        app = _App()..wish(.up);
        await app.proxy.settled;
        expect(await app.window.askToQuit(reason), isTrue);
        final isKept = reason == QuitReason.installer;
        final control = app.native.systemProxy;
        expect(control.hold, isKept ? ProxyHold.held : ProxyHold.notHeld);
        expect(control.calls.contains('restore'), !isKept);
        expect(app.done.last, 'end');
      }
    });

    test('that is turned down does not stop a connection meanwhile', () async {
      app
        ..answer = Completer()
        ..wish(.starting);
      final asked = app.window.askToQuit(QuitReason.user);
      await pumpEventQueue();
      app.wish(.up);
      await app.proxy.settled;
      app.answer!.complete(false);
      expect(await asked, isFalse);
      expect(app.proxy.value.state, ProxyState.on);
      expect(app.native.systemProxy.hold, ProxyHold.held);
    });

    test('by a signal is not asked about', () async {
      expect(await app.window.askToQuit(QuitReason.signal), isTrue);
      expect(app.asked, 0);
      expect(app.done.last, 'end');
    });

    test('by the end of the session only saves on Windows', () async {
      for (final system in [TargetPlatform.windows, TargetPlatform.macOS]) {
        debugDefaultTargetPlatformOverride = system;
        app = _App();
        expect(await app.window.askToQuit(QuitReason.session), isTrue);
        await pumpEventQueue();
        expect(app.asked, 0);
        expect(
          app.done,
          system == TargetPlatform.windows
              ? ['save']
              : ['deadline 3', ..._all, 'end'],
        );
      }
      debugDefaultTargetPlatformOverride = null;
    });

    test('of the system goes ahead while the user still thinks', () async {
      app.answer = Completer();
      final user = app.window.askToQuit(QuitReason.user);
      await pumpEventQueue();
      expect(await app.window.askToQuit(QuitReason.signal), isTrue);
      app.answer!.complete(false);
      expect(await user, isTrue, reason: 'it is leaving already');
    });
  });

  test('the close button hides or leaves, as it is set', () async {
    app.window.askToClose();
    await pumpEventQueue();
    expect(app.window.snapshot.visible, isFalse);
    expect(app.done, isEmpty);

    app.closesToTray = false;
    app.window.askToClose();
    await pumpEventQueue();
    expect(app.asked, 1);
    expect(app.done.last, 'end');
  });

  test('the program ends in time even when everything hangs', () async {
    final folder = Directory.systemTemp.createTempSync('deadline');
    addTearDown(() => folder.deleteSync(recursive: true));
    final deadline = File('lib/desktop/window/deadline.dart').absolute.uri;
    final program = File('${folder.path}/main.dart')
      ..writeAsStringSync('''
import 'dart:io';
import '$deadline';

Future<void> main() async {
  await endAfter(const Duration(milliseconds: 500));
  stdout.writeln('hanging');
  await stdout.flush();
  sleep(const Duration(seconds: 30));
}
''');
    final running = await Process.start('dart', [
      program.path,
    ], runInShell: Platform.isWindows);
    await running.stdout.first;
    final watch = Stopwatch()..start();
    await running.exitCode;
    expect(watch.elapsed, lessThan(const Duration(seconds: 5)));
  });
}

final class _App implements DepartureSteps, LocalPort {
  final native = FakeNative();
  late final window = native.window..appear();
  late final proxy = SystemProxy(control: native.systemProxy, ports: this);
  final done = <String>[];
  final started = <String>[];
  String? _hangs;
  String? _fails;
  bool closesToTray = true;
  Completer<bool>? answer;
  Completer<void>? holdsCore;
  Completer<void>? holdsSave;
  int asked = 0;
  bool _isHidden = false;

  late final departure = Departure(
    window: window,
    steps: this,
    endAfter: (limit) async => done.add('deadline ${limit.inSeconds}'),
  );
  late final requests = WindowRequests(
    window: window,
    departure: departure,
    closesToTray: () => closesToTray,
    mayLeave: () async {
      asked++;
      return await answer?.future ?? true;
    },
    onError: (error, _) => fail('$error'),
  );

  _App() {
    requests;
  }

  void wish(LinkState link) => proxy.update(
    ProxyWish(isOn: true, link: link, port: 7890, bypass: const []),
  );

  @override
  bool isProtected = false;

  set hangs(String step) {
    _hangs = step;
    if ({'window', 'all'}.contains(step)) {
      window.delay = Departure.limit;
    }
  }

  set fails(String step) {
    _fails = step;
    if (step == 'window') {
      window.failNext();
    }
  }

  /// The window is asked directly, so it is looked at before each step after it.
  void _noteWindow() {
    if (!_isHidden && !window.snapshot.visible) {
      _isHidden = true;
      done.add('window');
    }
  }

  Future<void> _step(String name, {String? as, Completer<void>? held}) async {
    _noteWindow();
    started.add(name);
    if (_fails == name) {
      throw StateError('no');
    }
    if (_hangs == name || _hangs == 'all') {
      await Completer<void>().future;
    }
    await held?.future;
    done.add(as ?? name);
  }

  @override
  Future<void> save() => _step('save', held: holdsSave);

  @override
  Future<void> dismissTray() => _step('tray');

  @override
  Future<void> leaveProxy({required bool forUpdate}) async {
    await _step('proxy', as: forUpdate ? 'proxy for an update' : null);
    await proxy.leave(forUpdate: forUpdate);
  }

  @override
  Future<void> open(int port) async {}

  @override
  Future<void> close(int port) async {}

  @override
  Future<void> stopCore({required bool forUpdate}) => _step(
    'core',
    as: forUpdate ? 'core for an update' : null,
    held: holdsCore,
  );

  @override
  void end() => done.add('end');

  @override
  void onFailure(String step, Object error, StackTrace trace) {
    if (error is! TimeoutException) {
      done.add('$step failed');
    }
  }
}

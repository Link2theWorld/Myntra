import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import '../support.dart';

/// One window, and the system around it.
abstract class WindowRig {
  AppWindow get window;
  void darken({required bool dark});
  void askToClose();

  /// Every answer that arrives.
  List<bool> askToQuit(QuitReason reason);
}

const look = (background: Color(0xFF102030), dark: true);

void windowContract(WindowRig Function() make) {
  late WindowRig rig;

  setUp(() => rig = make());

  Future<WindowSnapshot> open() => rig.window.open(
    title: 'Myntra',
    look: look,
    placement: const SavedPlacement(
      size: Size(500, 900),
      topLeft: Offset(20, 30),
    ),
  );

  test('opening leaves it hidden where it was left', () async {
    final opened = await open();
    expect(opened.visible, isFalse);
    expect(opened.bounds, const Rect.fromLTWH(20, 30, 500, 900));
    expect(rig.window.snapshot.bounds, opened.bounds);
  });

  test('every listener gets the current state first', () async {
    await open();
    await rig.window.show();
    await settle();
    final seen = <bool>[];
    final states = rig.window.snapshots.listen((now) => seen.add(now.isSeen));
    await settle();
    await rig.window.hide();
    await settle();
    await rig.window.show();
    await settle();
    rig.darken(dark: true);
    await settle();
    expect(seen.first, isTrue);
    expect(seen.last, isFalse);
    expect(rig.window.snapshot.screenDark, isTrue);
    await states.cancel();
  });

  test('a place to save comes before it hides', () async {
    await open();
    await rig.window.show();
    final saved = <SavedPlacement>[];
    final placements = rig.window.placements.listen(saved.add);
    await rig.window.hide();
    await settle();
    expect(saved.last.size, const Size(500, 900));
    await placements.cancel();
  });

  test('a request to quit waits for a listener and takes one answer', () async {
    await open();
    final answers = rig.askToQuit(QuitReason.user);
    await settle();
    final requests = <QuitRequest>[];
    final first = rig.window.quitRequests.listen(requests.add);
    await settle();
    expect(requests.single.reason, QuitReason.user);
    requests.single.answer(leave: false);
    requests.single.answer(leave: true);
    await settle();
    expect(answers, [false]);

    final later = <QuitRequest>[];
    final second = rig.window.quitRequests.listen(later.add);
    rig.askToQuit(QuitReason.installer);
    await settle();
    expect(requests, hasLength(1));
    expect(later.single.reason, QuitReason.installer);
    await first.cancel();
    await second.cancel();
  });

  test('a request to close is only told', () async {
    await open();
    await rig.window.show();
    int asked = 0;
    final requests = rig.window.closeRequests.listen((_) => asked++);
    rig.askToClose();
    await settle();
    expect(asked, 1);
    expect(rig.window.snapshot.visible, isTrue);
    await requests.cancel();
  });
}

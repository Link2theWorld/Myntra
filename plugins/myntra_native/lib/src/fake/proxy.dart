import 'dart:async';

import '../api/common.dart';
import '../api/proxy.dart';
import 'part.dart';

final class FakeProxy extends FakePart implements ProxyControl {
  final _notices = StreamController<ProxyNotice>.broadcast();

  ProxyHold hold = ProxyHold.notHeld;
  int? port;
  List<String> bypass = const [];
  List<ProxySkip> skips = const [];

  /// What an older version has left behind.
  bool hasLeftovers = false;

  /// From when Myntra began to leave.
  bool isLeaving = false;

  @override
  Future<ProxyReport> takeOver({
    required int port,
    required List<String> bypass,
  }) => act('takeOver $port', () {
    if (port < 1 || port > 65535) {
      throw const NativeFailure(FailureKind.invalid, 'proxy.port');
    }
    if (isLeaving) {
      return _report(ProxyOutcome.nothingToDo);
    }
    hold = ProxyHold.held;
    this.port = port;
    this.bypass = bypass;
    return _report(skips.isEmpty ? ProxyOutcome.done : ProxyOutcome.partly);
  });

  @override
  Future<ProxyReport> restore() => act('restore', _letGo);

  /// A connection that was cut off, as [hold] says, is kept for taking it up again.
  @override
  Future<ProxyReport> clearLeftovers({required int mixedPort}) => act(
    'clearLeftovers $mixedPort',
    () {
      final isCleared = hasLeftovers;
      hasLeftovers = false;
      return _report(isCleared ? ProxyOutcome.done : ProxyOutcome.nothingToDo);
    },
  );

  ProxyReport _letGo() {
    final isOurs = hold != ProxyHold.notHeld;
    hold = ProxyHold.notHeld;
    port = null;
    return _report(isOurs ? ProxyOutcome.done : ProxyOutcome.nothingToDo);
  }

  ProxyReport _report(ProxyOutcome outcome) => (
    outcome: outcome,
    skipped: outcome == ProxyOutcome.partly ? skips : const [],
    droppedBypass: const [],
  );

  @override
  Future<ProxyHold> inspect() => act('inspect', () => hold);

  @override
  Stream<ProxyNotice> get notices => _notices.stream;

  void notify(ProxyNotice notice) {
    if (notice == ProxyNotice.changedByOthers) {
      hold = ProxyHold.changedByOthers;
    }
    _notices.add(notice);
  }
}

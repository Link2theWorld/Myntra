import 'common.dart';

enum ProxyOutcome { done, partly, nothingToDo }

typedef ProxySkip = ({String place, FailureKind reason, int? osCode});

typedef ProxyReport = ({
  ProxyOutcome outcome,
  List<ProxySkip> skipped,
  List<String> droppedBypass,
});

enum ProxyHold { notHeld, held, changedByOthers }

enum ProxyNotice { changedByOthers, newPlaceCovered }

abstract interface class ProxyControl {
  Future<ProxyReport> takeOver({
    required int port,
    required List<String> bypass,
  });

  Future<ProxyReport> restore();

  Future<ProxyReport> clearLeftovers({required int mixedPort});

  Future<ProxyHold> inspect();

  Stream<ProxyNotice> get notices;
}

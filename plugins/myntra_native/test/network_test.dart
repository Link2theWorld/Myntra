import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/src/bridge/api/network.dart' as wire;
import 'package:myntra_native/src/real/network.dart';
import 'package:myntra_native/testing.dart';

import 'contract/network.dart';
import 'support.dart';

void main() {
  final system = _Wire()..install();

  group('fake', () => networkContract(_FakeRig.new));
  group('real', () => networkContract(() => _RealRig(system)));
}

final class _FakeRig implements NetworkRig {
  @override
  final FakeNetwork network = FakeNetwork();

  @override
  void change(Set<NetworkCause> causes, {required bool online}) =>
      network.change(causes, online: online);
}

final class _RealRig implements NetworkRig {
  _RealRig(this._system) {
    _system.reset();
  }

  final _Wire _system;

  @override
  final NetworkWatch network = RealNetwork();

  @override
  void change(Set<NetworkCause> causes, {required bool online}) => _system
    ..report(wire.NetworkPhase.changed, causes, online: online)
    ..report(wire.NetworkPhase.settled, causes, online: online);
}

final class _Wire extends PlayedWire {
  late StreamController<wire.NetworkMoment> _moments;
  int _sequence = 0;

  void reset() {
    _moments = StreamController();
    report(wire.NetworkPhase.baseline, const {}, online: true);
  }

  void report(
    wire.NetworkPhase phase,
    Set<NetworkCause> causes, {
    required bool online,
  }) => _moments.add(
    wire.NetworkMoment(
      sequence: _sequence++,
      phase: phase,
      causes: [
        for (final cause in causes) wire.NetworkCause.values.byName(cause.name),
      ],
      online: online,
      otherVpn: false,
    ),
  );

  @override
  Stream<wire.NetworkMoment> crateApiNetworkNetworkMoments() => _moments.stream;
}

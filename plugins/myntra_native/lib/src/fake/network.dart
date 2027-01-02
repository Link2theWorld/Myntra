import '../api/network.dart';
import '../network_moments.dart';
import '../streams.dart';
import 'part.dart';

final class FakeNetwork extends FakePart implements NetworkWatch {
  FakeNetwork({bool online = true})
    : _moments = Latest((
        sequence: 0,
        phase: NetworkPhase.baseline,
        causes: const {},
        online: online,
        otherVpn: false,
      ));

  final Latest<NetworkMoment> _moments;
  String? ownTunnel;

  @override
  NetworkMoment? get latest => _moments.value;

  @override
  Stream<NetworkMoment> get moments => momentsOf(_moments);

  @override
  void setOwnTunnel(String? name) {
    calls.add('setOwnTunnel $name');
    ownTunnel = name;
  }

  /// Reports the change, and by default that it has settled too.
  void change(
    Set<NetworkCause> causes, {
    bool? online,
    bool? otherVpn,
    bool settles = true,
  }) {
    _report(NetworkPhase.changed, causes, online, otherVpn);
    if (settles) {
      _report(NetworkPhase.settled, causes, online, otherVpn);
    }
  }

  void _report(
    NetworkPhase phase,
    Set<NetworkCause> causes,
    bool? online,
    bool? otherVpn,
  ) {
    final before = _moments.value!;
    _moments.add((
      sequence: before.sequence + 1,
      phase: phase,
      causes: causes,
      online: online ?? before.online,
      otherVpn: otherVpn ?? before.otherVpn,
    ));
  }
}

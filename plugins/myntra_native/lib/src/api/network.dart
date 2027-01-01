enum NetworkPhase { baseline, changed, settled }

enum NetworkCause { route, address, link, dns, otherVpn, woke, watchRestarted }

typedef NetworkMoment = ({
  int sequence,
  NetworkPhase phase,
  Set<NetworkCause> causes,
  bool online,
  bool otherVpn,
});

/// For a desktop only. Android tells its own changes in another way.
abstract interface class NetworkWatch {
  NetworkMoment? get latest;

  /// Every listener gets the current one first. A `baseline` is not a change.
  Stream<NetworkMoment> get moments;

  /// Changes of our own network card do not count.
  void setOwnTunnel(String? name);
}

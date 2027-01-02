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

  /// Every listener gets the current one first, as a `baseline`, which is not a
  /// change. Each `changed` is followed by a `settled` within about a second.
  Stream<NetworkMoment> get moments;

  /// Our own network card does not count. Say its name before it is there; after null
  /// it is left out for as long as it takes to go away.
  void setOwnTunnel(String? name);
}

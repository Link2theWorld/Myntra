import 'dart:async';

import 'package:myntra_native/myntra_native.dart';

/// On a phone the system side has no watch of its own. The code of the platform says
/// when something has changed, and this makes the same moments of it.
final class PhoneNetwork implements NetworkWatch {
  static const quiet = Duration(milliseconds: 300);
  static const longest = Duration(seconds: 1);

  final _changes = StreamController<NetworkMoment>.broadcast();
  final _causes = <NetworkCause>{};
  Timer? _untilQuiet;
  Timer? _untilLongest;
  NetworkMoment? _latest;

  @override
  NetworkMoment? get latest => _latest;

  @override
  late final Stream<NetworkMoment> moments = Stream.multi((listener) {
    final latest = _latest;
    if (latest != null) {
      listener.add(_moment(.baseline, latest.sequence, latest.otherVpn));
    }
    listener.onCancel = _changes.stream.listen(listener.add).cancel;
  });

  @override
  void setOwnTunnel(String? name) {}

  /// Each call is a change, except for the first. The platform does not say whether
  /// there is a network, so none is ever missed.
  void report({required bool hasVpn}) {
    final latest = _latest;
    if (latest == null) {
      _tell(_moment(.baseline, 0, hasVpn));
      return;
    }
    _causes.add(hasVpn == latest.otherVpn ? .route : .otherVpn);
    if (_untilLongest == null) {
      _untilLongest = Timer(longest, _settle);
      _tell(_moment(.changed, latest.sequence + 1, hasVpn));
    } else {
      _latest = _moment(latest.phase, latest.sequence, hasVpn);
    }
    _untilQuiet?.cancel();
    _untilQuiet = Timer(quiet, _settle);
  }

  void _settle() {
    _cancel();
    final latest = _latest!;
    _tell(_moment(.settled, latest.sequence + 1, latest.otherVpn));
    _causes.clear();
  }

  void _cancel() {
    _untilQuiet?.cancel();
    _untilLongest?.cancel();
    _untilLongest = null;
  }

  NetworkMoment _moment(NetworkPhase phase, int sequence, bool hasVpn) => (
    sequence: sequence,
    phase: phase,
    causes: phase == .baseline ? const {} : {..._causes},
    online: true,
    otherVpn: hasVpn,
  );

  void _tell(NetworkMoment moment) {
    _latest = moment;
    _changes.add(moment);
  }

  void dispose() {
    _cancel();
    unawaited(_changes.close());
  }
}

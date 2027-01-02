import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:myntra_native/myntra_native.dart';

typedef NetworkState = ({bool isOnline, bool hasOtherVpn});

abstract interface class NetworkDuties {
  /// The Core takes the new way out, and forgets the names it looked up on the old one.
  void updateCore();

  void checkExitAgain();

  void networkIsBack();
}

/// Everything that asks somebody on the internet waits until a change is over and there
/// is a network to ask over. The kill switch does not listen to this, and must not.
final class NetworkChanges extends ValueNotifier<NetworkState> {
  final NetworkDuties _duties;
  late final StreamSubscription<NetworkMoment> _moments;

  NetworkChanges({required NetworkWatch watch, required NetworkDuties duties})
    : _duties = duties,
      super((isOnline: true, hasOtherVpn: false)) {
    _moments = watch.moments.listen(_hear);
  }

  void _hear(NetworkMoment moment) {
    if (moment.phase == .changed) {
      _duties.updateCore();
      return;
    }
    final wasOnline = value.isOnline;
    value = (isOnline: moment.online, hasOtherVpn: moment.otherVpn);
    if (moment.phase == .baseline) {
      return;
    }
    _duties.updateCore();
    if (!moment.online) {
      return;
    }
    _duties.checkExitAgain();
    if (!wasOnline) {
      _duties.networkIsBack();
    }
  }

  @override
  void dispose() {
    unawaited(_moments.cancel());
    super.dispose();
  }
}

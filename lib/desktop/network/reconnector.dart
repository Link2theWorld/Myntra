import 'dart:async';

import 'package:flutter/foundation.dart';

enum ReconnectState {
  idle,

  waiting,
  trying,

  /// It is up to the user, or to a network that comes back.
  givenUp,
}

/// Connects again after the Core has ended by itself. Without any network all the tries
/// fail within seconds, so one that comes back starts them over.
final class Reconnector extends ValueNotifier<ReconnectState> {
  static const pauses = [
    Duration.zero,
    Duration(seconds: 1),
    Duration(seconds: 4),
    Duration(seconds: 10),
  ];

  static const steady = Duration(minutes: 1);

  final Future<bool> Function() _connect;
  Timer? _timer;
  int _tried = 0;
  bool _startsOver = false;

  int _round = 0;

  /// [connect] completes with whether the Core is up.
  Reconnector(Future<bool> Function() connect)
    : _connect = connect,
      super(.idle);

  /// The Core has ended though the user wants it.
  void broke() {
    if (value == .idle) {
      _wait();
    }
  }

  void networkIsBack() {
    switch (value) {
      case .idle:
        return;
      case .trying:
        _startsOver = true;
      case .waiting || .givenUp:
        _tried = 0;
        _wait();
    }
  }

  /// The user has connected or disconnected, or Myntra is leaving.
  void stop() {
    _round += 1;
    _timer?.cancel();
    _tried = 0;
    _startsOver = false;
    value = .idle;
  }

  void _wait() {
    _timer?.cancel();
    if (_tried == pauses.length) {
      value = .givenUp;
      return;
    }
    value = .waiting;
    _timer = Timer(pauses[_tried], _try);
    _tried += 1;
  }

  Future<void> _try() async {
    final round = _round;
    _startsOver = false;
    value = .trying;
    bool isUp;
    try {
      isUp = await _connect();
    } on Exception {
      isUp = false;
    }
    if (round != _round) {
      return;
    }
    if (isUp) {
      value = .idle;
      _timer = Timer(steady, () => _tried = 0);
      return;
    }
    if (_startsOver) {
      _tried = 0;
    }
    _wait();
  }

  @override
  void dispose() {
    _round += 1;
    _timer?.cancel();
    super.dispose();
  }
}

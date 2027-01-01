import 'dart:async';

import 'package:flutter_rust_bridge/flutter_rust_bridge.dart';

import '../api/common.dart';
import '../bridge/api/common.dart' as wire;

/// Runs a call over the bridge, and turns what it throws into a [NativeFailure].
Future<T> ask<T>(Future<T> Function() call) async {
  try {
    return await call();
  } on wire.Failure catch (failure, trace) {
    Error.throwWithStackTrace(failure.opened, trace);
  } on PanicException catch (panic, trace) {
    Error.throwWithStackTrace(
      NativeFailure(FailureKind.other, 'native.panic', detail: '$panic'),
      trace,
    );
  }
}

extension OpenedFailure on wire.Failure {
  NativeFailure get opened =>
      NativeFailure(kind.opened, code, osCode: osCode, detail: detail);
}

extension OpenedFailureKind on wire.FailureKind {
  FailureKind get opened => FailureKind.values.byName(name);
}

extension SealedRuns on Runs {
  wire.Runs get sealed => wire.Runs.values.byName(name);
}

/// Starts to listen on first use, because until then there is nothing to listen to.
final class Tap<T> {
  Tap(this._source, this._onEvent);

  final Stream<T> Function() _source;
  final void Function(T event) _onEvent;
  bool _isOpen = false;

  void open() {
    if (!_isOpen) {
      _isOpen = true;
      _source().listen(_onEvent);
    }
  }
}

import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart' show ProxyState;
import 'package:rust_api/rust_api.dart' as rust_api;
import 'package:rust_api/rust_api.dart' show SystemProxyHold;

export 'package:rust_api/rust_api.dart' show SystemProxyHold;

abstract interface class SystemProxy {
  Future<bool> start(int port, List<String> bypassDomain, String? pacScript);

  Future<bool> stop();

  Future<SystemProxyHold> hold();
}

class NativeSystemProxy implements SystemProxy {
  const NativeSystemProxy();

  @override
  Future<bool> start(int port, List<String> bypassDomain, String? pacScript) {
    return rust_api.startSystemProxy(
      port: port,
      bypassDomain: bypassDomain,
      pacScript: pacScript,
    );
  }

  @override
  Future<bool> stop() => rust_api.stopSystemProxy();

  @override
  Future<SystemProxyHold> hold() => rust_api.systemProxyHold();
}

/// Exit's stop goes through the same queue as every other change, so a start
/// still waiting behind a slow call cannot turn the proxy back on after it.
/// A stop also clears settings someone else made, so it only undoes a start
/// of this app. A held run keeps the proxy, whose closed port then refuses.
class SystemProxyQueue {
  static const _restorePace = Duration(minutes: 1);

  final SystemProxy _proxy;
  final DateTime Function() _now;
  Future<void> _tail = Future.value();
  bool _closed = false;
  ProxyState? _last;

  ProxyState? _set;
  bool? _taken;
  DateTime? _restoredAt;
  Future<bool?>? _rechecking;

  SystemProxyQueue(this._proxy, {DateTime Function() now = DateTime.now})
    : _now = now;

  /// Answers whether the proxy stands, or null where none is wanted.
  Future<bool?> apply(ProxyState state) => _enqueue(() async {
    if (_closed) return;
    _last = state;
    if (!state.systemProxy || !state.isStart && !state.held) {
      await _stop();
      return;
    }
    if (!state.isStart && _set != null && state.pacScript == null) return;
    await _start(state.isStart ? state : state.copyWith(pacScript: null));
  });

  Future<bool?> recheck() =>
      _rechecking ??= _recheck().whenComplete(() => _rechecking = null);

  Future<bool?> _recheck() => _enqueue(() async {
    final set = _set;
    if (_closed || set == null) return;
    switch (await _proxy.hold()) {
      case SystemProxyHold.kept:
        _taken = true;
      case SystemProxyHold.joined:
        await _start(set);
      case SystemProxyHold.lost:
        final now = _now();
        if (_restoredAt case final last?
            when now.difference(last) < _restorePace) {
          _taken = false;
          return;
        }
        _restoredAt = now;
        await _start(set);
      case SystemProxyHold.unknown:
    }
  });

  Future<bool?> restore() => _enqueue(() async {
    if (_set case final set? when !_closed) await _start(set);
  });

  Future<void> close({bool keep = false}) {
    _closed = true;
    return _enqueue(() async {
      if (!keep) return _stop();
      if (_last case final last? when _set != null && last.pacScript != null) {
        await _start(last.copyWith(pacScript: null));
      }
    });
  }

  Future<void> _start(ProxyState state) async {
    _set = state;
    _taken = false;
    _taken = await _proxy.start(state.port, state.bassDomain, state.pacScript);
    if (_taken == false) _logFailure();
  }

  Future<void> _stop() async {
    _taken = null;
    if (_set == null) {
      return;
    }
    if (!await _proxy.stop()) {
      _logFailure();
      return;
    }
    _set = null;
  }

  void _logFailure() {
    commonPrint.log('update system proxy failed', logLevel: LogLevel.warning);
  }

  Future<bool?> _enqueue(Future<void> Function() task) {
    final done = _tail.then((_) => task()).catchError((Object error) {
      commonPrint.log(
        'update system proxy failed: $error',
        logLevel: LogLevel.warning,
      );
    });
    _tail = done;
    return done.then((_) => _taken);
  }
}

String proxyEnvCommand(int port, {required bool isWindows}) {
  final url = 'http://127.0.0.1:$port';
  return isWindows ? '\$env:all_proxy="$url"' : 'export all_proxy=$url';
}

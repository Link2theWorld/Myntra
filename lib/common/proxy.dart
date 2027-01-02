import 'package:fl_clash/common/print.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart' show ProxyState;
import 'package:rust_api/rust_api.dart' as rust_api;

abstract interface class SystemProxy {
  Future<bool> start(int port, List<String> bypassDomain, String? pacScript);

  Future<bool> stop();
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
}

/// Exit's stop goes through the same queue as every other change, so a start
/// still waiting behind a slow call cannot turn the proxy back on after it.
/// A stop also clears settings someone else made, so it only undoes a start
/// of this app. A held run keeps the proxy, whose closed port then refuses.
class SystemProxyQueue {
  final SystemProxy _proxy;
  Future<void> _tail = Future.value();
  bool _closed = false;
  bool _applied = false;
  ProxyState? _last;

  SystemProxyQueue(this._proxy);

  Future<bool?> apply(ProxyState state) async {
    bool? taken;
    await _enqueue(() async {
      if (_closed) {
        return;
      }
      _last = state;
      if (!state.systemProxy || !state.isStart && !state.held) {
        await _stop();
        return;
      }
      if (!state.isStart && _applied && state.pacScript == null) {
        return;
      }
      _applied = true;
      taken = false;
      taken = state.isStart
          ? await _proxy.start(state.port, state.bassDomain, state.pacScript)
          : await _refuse(state);
      if (taken == false) {
        _logFailure();
      }
    });
    return taken;
  }

  Future<void> close({bool keep = false}) {
    _closed = true;
    return _enqueue(() async {
      if (!keep) return _stop();
      if (_last case final last? when _applied && last.pacScript != null) {
        await _refuse(last);
      }
    });
  }

  Future<bool> _refuse(ProxyState state) =>
      _proxy.start(state.port, state.bassDomain, null);

  Future<void> _stop() async {
    if (!_applied) {
      return;
    }
    if (!await _proxy.stop()) {
      _logFailure();
      return;
    }
    _applied = false;
  }

  void _logFailure() {
    commonPrint.log('update system proxy failed', logLevel: LogLevel.warning);
  }

  Future<void> _enqueue(Future<void> Function() task) {
    return _tail = _tail.then((_) => task()).catchError((Object error) {
      commonPrint.log(
        'update system proxy failed: $error',
        logLevel: LogLevel.warning,
      );
    });
  }
}

String proxyEnvCommand(int port, {required bool isWindows}) {
  final url = 'http://127.0.0.1:$port';
  return isWindows ? '\$env:all_proxy="$url"' : 'export all_proxy=$url';
}

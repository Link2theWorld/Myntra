import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../method.dart';
import 'concord_rpc.dart';
import 'concord_transport.dart';
import 'mynthe_words.dart';
import 'transport.dart';

typedef ConcordJson = Map<String, Object?>;

final class ConcordRpcError extends CoreMethodException {
  final String method;
  final int rpcCode;

  /// Whether the Core said what is wrong.
  final bool isExplained;

  ConcordRpcError(this.method, ConcordJson error)
    : rpcCode = error['code'] as int,
      isExplained = _messageOf(error) != null,
      super(
        code:
            (error['data'] as ConcordJson?)?['kind'] as String? ?? 'rpc_error',
        message: _messageOf(error) ?? 'The Core refused $method',
        details: error['data'],
      );

  /// In the Core's words, which name what is wrong but hold no secret.
  static String? _messageOf(ConcordJson error) {
    final data = error['data'];
    final issues = data is Map && data['issues'] is List
        ? [
            for (final issue in data['issues'] as List)
              if (issue case {'message': final String message}) message,
          ]
        : const <String>[];
    return issues.isNotEmpty ? issues.join('\n') : error['message'] as String?;
  }

  bool get fellBack => (details as ConcordJson?)?['fellBack'] == true;

  @override
  String toString() => 'ConcordRpcError($method, $code, $rpcCode, $message)';
}

final class ConcordCapabilities {
  final Set<String> methods;
  final ConcordJson features;

  ConcordCapabilities(ConcordJson hello, ConcordJson capabilities)
    : methods = Set.unmodifiable((hello['methods'] as List).cast<String>()),
      features = Map.unmodifiable(capabilities['features'] as ConcordJson);
}

enum ConcordEnginePhase {
  created,
  initialized,
  configured,
  running,
  failed;

  /// One a later Core adds is neither a run nor a failed one.
  static ConcordEnginePhase of(Object? state) =>
      values.asNameMap()[state] ?? initialized;
}

/// What a refused profile says of a TUN that did not open, with no fault.
const _tunCodes = {
  'permission_denied',
  'filter_service_off',
  'system_component_missing',
  'card_name_taken',
  'card_renamed',
  'card_failed',
};

/// Why the TUN could not open, in a fault or an issue of a refused profile.
bool isFilterServiceOff(Object? json) =>
    json is Map && json['code'] == 'filter_service_off';

final class ConcordServiceFault {
  final String service;
  final String? name;
  final String? address;
  final String reason;
  final String message;

  final bool lacksFilterService;

  /// Another program holds the lock of the TUN. Each launch of a Core gets one
  /// that nothing holds.
  final bool isTunTaken;

  ConcordServiceFault.fromJson(ConcordJson json)
    : service = json['service'] as String,
      name = json['name'] as String?,
      address = json['address'] as String?,
      reason = json['reason'] as String,
      message = json['message'] as String,
      lacksFilterService = isFilterServiceOff(json),
      isTunTaken =
          json['service'] == 'tun' && myntheTunIsTaken('${json['message']}');
}

final class ConcordEngineStatus {
  final ConcordEnginePhase phase;
  final String? kind;
  final List<ConcordServiceFault> faults;

  ConcordEngineStatus.fromJson(ConcordJson json)
    : phase = ConcordEnginePhase.of(json['state']),
      kind = json['kind'] as String?,
      faults = List.unmodifiable([
        for (final fault in (json['faults'] as List? ?? const []))
          ConcordServiceFault.fromJson(fault as ConcordJson),
      ]);

  bool get isReady => phase == ConcordEnginePhase.running && faults.isEmpty;
}

/// What could not open, whether a start failed for it or the Core turned a
/// profile down and went on without. The profile itself may be fine.
List<ConcordServiceFault> concordServiceFaults(Object? error) =>
    switch (error) {
      CoreMethodException(details: ConcordEngineStatus(:final faults)) =>
        faults,
      CoreMethodException(
        code: 'rejected',
        details: {'issues': final List<Object?> issues},
      ) =>
        [
          for (final issue in issues)
            if (issue case {'fault': final ConcordJson fault})
              ConcordServiceFault.fromJson(fault)
            else if (issue case {
              'code': final String code,
              'message': final String message,
            } when _tunCodes.contains(code))
              ConcordServiceFault.fromJson({
                'service': 'tun',
                'reason': code,
                'code': code,
                'message': message,
              }),
        ],
      _ => const [],
    };

/// Whether a start failed in a way that one of another Core would not.
bool concordNeedsNewCore(Object? error) => switch (error) {
  CoreMethodException(details: ConcordEngineStatus(:final faults)) =>
    faults.any((fault) => fault.isTunTaken),
  _ => false,
};

final class _Request {
  final completer = Completer<ConcordJson>();
  final String method;
  final void Function(ConcordJson)? onResult;

  _Request(this.method, this.onResult);
}

final class ConcordRpc implements ConcordStreamRpc {
  final DesktopCoreTransport _transport;
  final _pending = <int, _Request>{};
  final _watches =
      <
        int,
        ({void Function(ConcordJson) receive, void Function() disconnect})
      >{};
  late final StreamSubscription<Uint8List> _frames;
  late final StreamSubscription<DesktopTransportEvent> _events;
  int _nextId = 0;
  int _maxRequest = concordMaxRequest;

  ConcordRpc(this._transport) {
    _frames = _transport.frames.listen(_receive);
    _events = _transport.events.listen((event) {
      if (event is TransportDisconnected || event is TransportFailed) {
        _disconnect();
      }
    });
  }

  Future<ConcordCapabilities> negotiate() async {
    _maxRequest = concordMaxRequest;
    final hello = await call('core.hello', {
      'protocol': {'min': 1, 'max': 1},
      'client': {'name': 'Myntra', 'version': 'developer'},
    });
    if (hello['protocol'] != 1) {
      throw const FormatException('Unsupported Concord protocol');
    }
    final limits = hello['limits'] as ConcordJson;
    _maxRequest = limits['maxMessage'] as int;
    return ConcordCapabilities(hello, await call('core.capabilities'));
  }

  @override
  Future<ConcordJson> call(
    String method, [
    ConcordJson params = const {},
    Duration timeout = concordTimeout,
  ]) => _request(++_nextId, method, params, timeout);

  Future<ConcordJson> _request(
    int id,
    String method,
    ConcordJson params,
    Duration timeout, {
    void Function(ConcordJson)? onResult,
  }) async {
    final request = _Request(method, onResult);
    _pending[id] = request;
    try {
      _send(method, params, id: id);
      return await request.completer.future.timeout(
        timeout,
        onTimeout: () {
          _notify('\$/cancel', {'id': id});
          throw TimeoutException('Concord did not answer $method', timeout);
        },
      );
    } finally {
      _pending.remove(id);
    }
  }

  @override
  Future<ConcordSubscription> subscribe(
    String method, {
    ConcordJson params = const {},
    int credit = 4,
  }) async {
    final id = ++_nextId;
    late final ConcordSubscription subscription;
    await _request(
      id,
      method,
      {...params, 'credit': credit},
      concordTimeout,
      onResult: (result) {
        final sub = result['sub'] as int;
        subscription = ConcordSubscription(
          requestId: id,
          sub: sub,
          snapshot: result['snapshot'],
          sendCredit: (sub, n) async =>
              _notify('\$/credit', {'sub': sub, 'n': n}),
          sendCancel: (requestId, sub) async {
            if (_watches.remove(sub) != null) {
              _notify('\$/cancel', {'id': requestId});
            }
          },
        );
        _watches[sub] = (
          receive: (message) {
            final resync = message['resync'] == true;
            if (resync) _watches.remove(sub);
            subscription.deliver(
              ConcordStreamBatch(
                sub: sub,
                seq: message['seq'] as int? ?? 0,
                items: message['data'] as List? ?? const [],
                dropped: message['dropped'] as int? ?? 0,
                resync: resync,
              ),
            );
          },
          disconnect: subscription.closeRemote,
        );
      },
    );
    return subscription;
  }

  /// The Core sends this many messages ahead of the credit for them, and none
  /// at all to a watch that asks for no amount.
  static const _watchCredit = 4;

  Stream<Object?> watch(String method, [ConcordJson params = const {}]) {
    final output = StreamController<Object?>(sync: true);
    int? generation;
    int? id;
    int? sub;
    var credits = 0;
    var cancelled = false;

    void cancel() {
      if (sub != null) _watches.remove(sub);
      if (id != null && generation == _transport.connection?.generation) {
        _notify('\$/cancel', {'id': id});
      }
      sub = null;
      id = null;
      credits = 0;
    }

    void credit() {
      if (credits == 0 || cancelled || output.isPaused) return;
      _notify('\$/credit', {'sub': sub, 'n': credits});
      credits = 0;
    }

    Future<void> open() async {
      final requestId = ++_nextId;
      id = requestId;
      try {
        await _request(
          requestId,
          method,
          {...params, 'credit': _watchCredit},
          concordTimeout,
          onResult: (result) {
            if (cancelled) return;
            sub = result['sub'] as int;
            _watches[sub!] = (
              receive: (message) {
                if (message['resync'] == true) {
                  cancel();
                  unawaited(open());
                  return;
                }
                for (final event in message['data'] as List) {
                  if (cancelled) return;
                  output.add(event);
                }
                credits++;
                credit();
              },
              disconnect: () => unawaited(output.close()),
            );
            if (result.containsKey('snapshot')) output.add(result['snapshot']);
          },
        );
      } catch (error, stack) {
        if (!cancelled && !output.isClosed) {
          output.addError(error, stack);
          unawaited(output.close());
        }
      }
    }

    output
      ..onListen = () {
        generation = _transport.connection?.generation;
        unawaited(open());
      }
      ..onResume = credit
      ..onCancel = () {
        cancelled = true;
        cancel();
      };
    return output.stream;
  }

  void _send(String method, ConcordJson params, {int? id}) {
    if (_transport.connection == null) {
      throw const CoreMethodException(
        code: 'transport_disconnected',
        message: 'Concord is not connected',
      );
    }
    final data = utf8.encode(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': ?id,
        'method': method,
        'params': params,
      }),
    );
    if (data.length > _maxRequest) {
      throw const CoreMethodException(
        code: 'payload_too_large',
        message: 'Concord request exceeds its message limit',
      );
    }
    _transport.send(data);
  }

  void _notify(String method, ConcordJson params) {
    try {
      _send(method, params);
    } on CoreMethodException {
      return;
    } on StateError {
      return;
    }
  }

  void _receive(Uint8List frame) {
    try {
      final message = jsonDecode(utf8.decode(frame)) as ConcordJson;
      if (message['jsonrpc'] != '2.0') {
        throw const FormatException('Invalid Concord RPC response');
      }
      if (message['method'] == '\$/event') {
        final params = message['params'] as ConcordJson;
        _watches[params['sub']]?.receive(params);
        return;
      }
      final request = _pending[message['id']];
      if (request == null || request.completer.isCompleted) return;
      final error = message['error'] as ConcordJson?;
      if (error != null) {
        request.completer.completeError(ConcordRpcError(request.method, error));
      } else {
        final result = message['result'] as ConcordJson;
        request.onResult?.call(result);
        request.completer.complete(result);
      }
    } catch (_) {
      _disconnect();
      _transport.reset().ignore();
    }
  }

  void _disconnect() {
    for (final request in _pending.values) {
      if (!request.completer.isCompleted) {
        request.completer.completeError(
          const CoreMethodException(
            code: 'transport_disconnected',
            message: 'Concord disconnected',
          ),
        );
      }
    }
    _pending.clear();
    final watches = _watches.values.toList(growable: false);
    _watches.clear();
    for (final watch in watches) {
      watch.disconnect();
    }
  }

  Future<void> close() async {
    _disconnect();
    await _frames.cancel();
    await _events.cancel();
  }
}

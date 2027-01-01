import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/src/bridge/api/common.dart' as wire;
import 'package:myntra_native/src/bridge/api/helper.dart' as wire;
import 'package:myntra_native/src/real/helper.dart';
import 'package:myntra_native/testing.dart';

import 'contract/helper.dart';
import 'support.dart';

void main() {
  final system = _Wire()..install();

  group('fake', () => helperContract(_FakeRig.new));
  group('real', () => helperContract(() => _RealRig(system)));
}

final class _FakeRig implements HelperRig {
  @override
  final FakeHelper helper = FakeHelper();

  @override
  void answer(String request, HelperReply reply) =>
      helper.replies[request] = reply;

  @override
  void holdAnswers() => helper.delay = const Duration(seconds: 1);
}

final class _RealRig implements HelperRig {
  _RealRig(this._system) {
    _system.reset();
  }

  final _Wire _system;

  @override
  final HelperLine helper = RealHelper();

  @override
  void answer(String request, HelperReply reply) =>
      _system.replies[request] = reply;

  @override
  void holdAnswers() => _system.isHeld = true;
}

final class _Wire extends PlayedWire {
  final Map<String, HelperReply> replies = {};
  final Map<int, Completer<wire.HelperReply>> _held = {};
  bool isHeld = false;

  void reset() {
    replies.clear();
    isHeld = false;
  }

  @override
  Future<wire.HelperReply> crateApiHelperHelperSend({
    required wire.HelperRequest request,
  }) async {
    final reply = replies['${request.method} ${request.path}'];
    if (reply == null) {
      throw _failure('helper.not-there');
    }
    if (isHeld) {
      return (_held[request.ticket] = Completer()).future;
    }
    return wire.HelperReply(
      status: reply.status,
      protocol: reply.protocol,
      body: reply.body,
    );
  }

  @override
  void crateApiHelperHelperCancel({required int ticket}) =>
      _held.remove(ticket)?.completeError(_failure('helper.cancelled'));

  wire.Failure _failure(String code) =>
      wire.Failure(kind: wire.FailureKind.closed, code: code, detail: '');
}

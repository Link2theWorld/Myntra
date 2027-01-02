import 'dart:math';

import '../api/helper.dart';
import '../bridge/api/helper.dart' as wire;
import 'wire.dart';

final class RealHelper implements HelperLine {
  /// Calls from before a hot restart may still be on their way.
  int _tickets = Random().nextInt(1 << 30);

  @override
  HelperCall send(
    String method,
    String path, {
    String? json,
    Duration connect = const Duration(milliseconds: 300),
    required Duration within,
  }) => _RealCall(
    wire.HelperRequest(
      ticket: _tickets++,
      method: method,
      path: path,
      body: json,
      connectMs: connect.inMilliseconds,
      replyMs: within.inMilliseconds,
    ),
  );

  @override
  Future<bool> isRunning(int pid) => ask(() => wire.helperIsRunning(pid: pid));
}

final class _RealCall implements HelperCall {
  _RealCall(this._request) {
    reply = _ask();
  }

  final wire.HelperRequest _request;
  bool _isOver = false;

  @override
  late final Future<HelperReply> reply;

  Future<HelperReply> _ask() async {
    try {
      final reply = await ask(() => wire.helperSend(request: _request));
      return (status: reply.status, protocol: reply.protocol, body: reply.body);
    } finally {
      _isOver = true;
    }
  }

  @override
  void cancel() {
    if (!_isOver) {
      wire.helperCancel(ticket: _request.ticket);
    }
  }
}

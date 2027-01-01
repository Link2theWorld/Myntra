import '../api/helper.dart';
import '../bridge/api/helper.dart' as wire;
import 'wire.dart';

final class RealHelper implements HelperLine {
  int _tickets = 0;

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
}

final class _RealCall implements HelperCall {
  _RealCall(this._request) : reply = _ask(_request);

  final wire.HelperRequest _request;

  @override
  final Future<HelperReply> reply;

  static Future<HelperReply> _ask(wire.HelperRequest request) async {
    final reply = await ask(() => wire.helperSend(request: request));
    return (status: reply.status, protocol: reply.protocol, body: reply.body);
  }

  @override
  void cancel() => wire.helperCancel(ticket: _request.ticket);
}

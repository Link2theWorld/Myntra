import 'dart:async';

import '../api/common.dart';
import '../api/helper.dart';
import 'part.dart';

final class FakeHelper extends FakePart implements HelperLine {
  /// By `METHOD /path`.
  final Map<String, HelperReply> replies = {};
  final Set<int> running = {};

  @override
  HelperCall send(
    String method,
    String path, {
    String? json,
    Duration connect = const Duration(milliseconds: 300),
    required Duration within,
  }) => FakeHelperCall(
    act('$method $path${json == null ? '' : ' $json'}', () {
      final reply = replies['$method $path'];
      if (reply == null) {
        throw const NativeFailure(FailureKind.notReady, 'helper.not-there');
      }
      return reply;
    }),
  );

  @override
  Future<bool> isRunning(int pid) async => running.contains(pid);
}

final class FakeHelperCall implements HelperCall {
  FakeHelperCall(Future<HelperReply> reply) {
    reply.then(_finish, onError: _fail);
  }

  final _reply = Completer<HelperReply>();
  bool isCancelled = false;

  @override
  Future<HelperReply> get reply => _reply.future;

  void _finish(HelperReply reply) {
    if (!_reply.isCompleted) {
      _reply.complete(reply);
    }
  }

  void _fail(Object error, StackTrace trace) {
    if (!_reply.isCompleted) {
      _reply.completeError(error, trace);
    }
  }

  @override
  void cancel() {
    if (!_reply.isCompleted) {
      isCancelled = true;
      _reply.completeError(
        const NativeFailure(FailureKind.closed, 'helper.cancelled'),
      );
    }
  }
}

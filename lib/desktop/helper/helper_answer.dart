import 'dart:convert';

import 'package:myntra_native/myntra_native.dart';

typedef Json = Map<String, Object?>;

/// The Helper understood and said no. When it cannot be reached, or stops answering,
/// that is a [NativeFailure], and nobody knows what it has done by then.
final class HelperRefusal implements Exception {
  const HelperRefusal(
    this.status, {
    this.code = '',
    this.message = '',
    this.reason,
    this.osError,
  });

  factory HelperRefusal.of(HelperReply reply) {
    final said = _object(reply.body) ?? const {};
    final details = said['details'];
    final message = _text(said['message']);
    return HelperRefusal(
      reply.status,
      code: _text(said['code']),
      message: message,
      reason: said['reason'] as String?,
      osError: switch (details) {
        {'osError': final int number} => number,
        _ => int.tryParse(_inMessage.firstMatch(message)?[1] ?? ''),
      },
    );
  }

  /// Where a Helper from before `details` has the number.
  static final _inMessage = RegExp(r'os error (\d+)');

  final int status;
  final String code;
  final String message;
  final String? reason;
  final int? osError;

  /// A Helper may repeat what it was asked.
  HelperRefusal without(String secret) => HelperRefusal(
    status,
    code: code,
    message: message.replaceAll(secret, 'the secret'),
    reason: reason,
    osError: osError,
  );

  /// The Helper says so only when it is certain that no core was started.
  bool get hasStartedNothing =>
      const {'coreVerificationFailed', 'processLaunchFailed'}.contains(code);

  /// A virus scanner or a policy of Windows keeps the core from being started.
  bool get isBlockedByWindows =>
      code == 'processLaunchFailed' && const {225, 577, 1260}.contains(osError);

  @override
  String toString() => [
    'the Helper refused: $status',
    if (code.isNotEmpty) code,
    if (reason != null) reason,
    if (osError != null) 'system $osError',
    if (message.isNotEmpty) message,
  ].join(', ');
}

/// What the Helper said makes no sense.
const garbledAnswer = NativeFailure(FailureKind.invalid, 'helper.garbled');

/// Of an answer that is not a refusal. One without a body is an empty object.
Json readAnswer(HelperReply reply) {
  if (reply.status < 200 || reply.status > 299) {
    throw HelperRefusal.of(reply);
  }
  return reply.body.trim().isEmpty
      ? const {}
      : _object(reply.body) ?? (throw garbledAnswer);
}

int readStarted(HelperReply reply, String secret) =>
    switch (readAnswer(reply)) {
      {'sessionId': final String session, 'pid': final int pid}
          when session == secret && pid > 0 =>
        pid,
      _ => throw garbledAnswer,
    };

/// Comes back only when that core is certain not to run any more.
void readStopped(HelperReply reply, String secret) {
  final answer = readAnswer(reply);
  final reason = answer['reason'];
  final isCertain =
      answer['sessionId'] == secret &&
      switch (answer['stopped']) {
        true => reason == null,
        false => reason == 'notRunning',
        _ => false,
      };
  if (!isCertain) {
    throw garbledAnswer;
  }
}

Json? _object(String body) {
  try {
    return json.decode(body) as Json;
  } on Object {
    return null;
  }
}

String _text(Object? value) => value is String ? value : '';

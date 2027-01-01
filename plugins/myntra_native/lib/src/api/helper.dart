typedef HelperReply = ({int status, String? protocol, String body});

abstract interface class HelperCall {
  Future<HelperReply> get reply;

  /// Hangs up, so the Helper notices.
  void cancel();
}

abstract interface class HelperLine {
  HelperCall send(
    String method,
    String path, {
    String? json,
    Duration connect = const Duration(milliseconds: 300),
    required Duration within,
  });
}

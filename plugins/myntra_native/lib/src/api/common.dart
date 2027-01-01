typedef Identity = ({
  String displayName,
  String appId,
  List<String> schemes,
  String dataDir,
  String cacheDir,
});

enum FailureKind {
  unsupported,
  notReady,
  denied,
  needsAdmin,
  managedByAdmin,
  busy,
  timedOut,
  invalid,
  closed,
  other,
}

/// The one thing the system side throws. The interface translates [code], and
/// [detail] is for the log only.
final class NativeFailure implements Exception {
  final FailureKind kind;
  final String code;
  final int? osCode;
  final String detail;

  const NativeFailure(this.kind, this.code, {this.osCode, this.detail = ''});

  @override
  String toString() => [
    'NativeFailure(${kind.name}, $code',
    if (osCode != null) ', system $osCode',
    if (detail.isNotEmpty) ', $detail',
    ')',
  ].join();
}

/// What the system side has already done by the time the interface is told, however
/// busy the interface is.
enum Runs { notifyOnly, showWindow, toggleWindow }

/// [level] goes from 0, the finest, to 4, an error.
typedef NativeLogLine = ({int level, String block, String text});

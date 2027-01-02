import 'package:myntra_native/myntra_native.dart';

/// Why the system proxy is not as it should be, as far as the user can do something
/// about it. Everything else is [other], along with what the system said.
enum TroubleKind {
  needsAdmin,
  unsupportedDesktop,
  managedByAdmin,
  portClosed,

  /// Another Myntra of the same user has the settings.
  inUse,
  timedOut,
  other,
}

typedef ProxyTrouble = ({TroubleKind kind, int? osCode});

ProxyTrouble troubleOf(NativeFailure failure) => (
  kind: switch (failure) {
    NativeFailure(code: 'proxy.in-use') => .inUse,
    NativeFailure(code: 'proxy.port-closed') => .portClosed,
    NativeFailure(kind: .needsAdmin) => .needsAdmin,
    NativeFailure(kind: .unsupported) => .unsupportedDesktop,
    NativeFailure(kind: .managedByAdmin) => .managedByAdmin,
    NativeFailure(kind: .timedOut) => .timedOut,
    _ => .other,
  },
  osCode: failure.osCode,
);

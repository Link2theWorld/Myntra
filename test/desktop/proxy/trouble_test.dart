import 'package:fl_clash/desktop/proxy/trouble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

void main() {
  test('every reason the user can do something about is told apart', () {
    TroubleKind kind(FailureKind kind, [String code = 'proxy.other']) =>
        troubleOf(NativeFailure(kind, code)).kind;
    expect(kind(.needsAdmin), TroubleKind.needsAdmin);
    expect(kind(.unsupported), TroubleKind.unsupportedDesktop);
    expect(kind(.managedByAdmin), TroubleKind.managedByAdmin);
    expect(kind(.timedOut), TroubleKind.timedOut);
    expect(kind(.notReady, 'proxy.port-closed'), TroubleKind.portClosed);
    expect(kind(.busy, 'proxy.in-use'), TroubleKind.inUse);
    expect(kind(.busy), TroubleKind.other);
    expect(troubleOf(const NativeFailure(.other, 'x', osCode: 4)), (
      kind: TroubleKind.other,
      osCode: 4,
    ));
  });
}

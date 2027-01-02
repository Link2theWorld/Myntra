import 'package:myntra_native/myntra_native.dart';

/// Windows 11 with this on may refuse programs that few people have.
enum SmartAppControl { off, on, evaluating }

/// Null where there is no such thing.
Future<SmartAppControl?> readSmartAppControl(LaunchControl launch) async {
  final state = await launch.readMachineDword(
    r'SYSTEM\CurrentControlSet\Control\CI\Policy',
    'VerifiedAndReputablePolicyState',
  );
  return switch (state) {
    0 => SmartAppControl.off,
    1 => SmartAppControl.on,
    2 => SmartAppControl.evaluating,
    _ => null,
  };
}

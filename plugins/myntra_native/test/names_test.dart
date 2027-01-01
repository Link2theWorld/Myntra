import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/src/bridge/api/channel.dart' as wire;
import 'package:myntra_native/src/bridge/api/common.dart' as wire;
import 'package:myntra_native/src/bridge/api/icons.dart' as wire;
import 'package:myntra_native/src/bridge/api/network.dart' as wire;
import 'package:myntra_native/src/bridge/api/proxy.dart' as wire;
import 'package:myntra_native/src/bridge/api/shortcuts.dart' as wire;
import 'package:myntra_native/src/bridge/api/tray.dart' as wire;
import 'package:myntra_native/src/bridge/api/window.dart' as wire;

void main() {
  /// The generator renames what is a word of the language, such as `on`.
  const sameNames = <(List<Enum>, List<Enum>)>[
    (FailureKind.values, wire.FailureKind.values),
    (Runs.values, wire.Runs.values),
    (QuitReason.values, wire.QuitReason.values),
    (TrayRowKind.values, wire.TrayRowKind.values),
    (TrayOutcome.values, wire.TrayOutcome.values),
    (TrayPlace.values, wire.TrayPlace.values),
    (ShortcutModifier.values, wire.ShortcutModifier.values),
    (ShortcutProblem.values, wire.ShortcutProblem.values),
    (AppIconKind.values, wire.AppIconKind.values),
    (ProxyOutcome.values, wire.ProxyOutcome.values),
    (ProxyHold.values, wire.ProxyHold.values),
    (ProxyNotice.values, wire.ProxyNotice.values),
    (NetworkPhase.values, wire.NetworkPhase.values),
    (NetworkCause.values, wire.NetworkCause.values),
    (SendOutcome.values, wire.SendOutcome.values),
  ];

  for (final (ours, theirs) in sameNames) {
    test('${ours.first.runtimeType} has the same names over the bridge', () {
      expect(
        theirs.map((value) => value.name),
        ours.map((value) => value.name),
      );
    });
  }
}

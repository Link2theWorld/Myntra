import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import '../support.dart';

const _taken = 0x0007003A;

abstract class ShortcutsRig {
  GlobalShortcuts get shortcuts;
  void take(int usbKey);
  void press(String id);
}

void shortcutsContract(ShortcutsRig Function() make) {
  late ShortcutsRig rig;

  setUp(() => rig = make()..take(_taken));

  const window = Shortcut(
    'window',
    usbKey: 0x00070010,
    modifiers: {ShortcutModifier.control, ShortcutModifier.alt},
    description: 'Show Myntra',
    runs: Runs.toggleWindow,
  );
  const tunnel = Shortcut(
    'tunnel',
    usbKey: _taken,
    modifiers: {ShortcutModifier.meta},
    description: 'Connect',
  );

  test('every one of the list gets its own answer', () async {
    final results = await rig.shortcuts.apply(const [window, tunnel]);
    expect(results.map((result) => (result.id, result.problem)), [
      ('window', null),
      ('tunnel', ShortcutProblem.takenByApp),
    ]);
    expect(await rig.shortcuts.check(tunnel), ShortcutProblem.takenByApp);
    expect(await rig.shortcuts.check(window), isNull);
  });

  test('only what was applied last is pressed', () async {
    final pressed = <String>[];
    final presses = rig.shortcuts.presses.listen(pressed.add);
    await rig.shortcuts.apply(const [window]);
    rig.press('window');
    await settle();
    await rig.shortcuts.apply(const []);
    rig.press('window');
    await settle();
    expect(pressed, ['window']);
    await presses.cancel();
  });
}

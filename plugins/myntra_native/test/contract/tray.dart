import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import '../support.dart';

/// One tray, and the system around it.
abstract class TrayRig {
  TrayControl get tray;
  TrayPicture? get shown;
  void putAt(TrayPlace place);
  void click();
  void choose(String id);
}

const picture = TrayPicture(
  icon: '/icons/on.png',
  label: 'Myntra',
  speed: (up: '1 KB/s', down: '2 MB/s'),
  rows: [
    TrayRow('show', 'Show', runs: Runs.showWindow),
    TrayRow('', '', kind: TrayRowKind.line),
    TrayRow(
      'modes',
      'Modes',
      kind: TrayRowKind.group,
      children: [
        TrayRow('mode.rule', 'Rule', kind: TrayRowKind.tick, ticked: true),
      ],
    ),
  ],
);

void trayContract(TrayRig Function() make) {
  late TrayRig rig;

  setUp(() => rig = make());

  test('a picture arrives whole', () async {
    expect(await rig.tray.present(picture), TrayOutcome.shown);
    final shown = rig.shown!;
    expect(shown.icon, picture.icon);
    expect(shown.label, picture.label);
    expect(shown.speed, picture.speed);
    expect(shown.rows.map((row) => row.id), ['show', '', 'modes']);
    expect(shown.rows.first.runs, Runs.showWindow);
    final child = shown.rows.last.children.single;
    expect(
      (child.id, child.kind, child.ticked),
      ('mode.rule', TrayRowKind.tick, true),
    );
  });

  test('every listener gets the place first and then each change', () async {
    await rig.tray.present(picture);
    rig.putAt(TrayPlace.absent);
    await settle();
    expect(rig.tray.place, TrayPlace.absent);
    final one = <TrayPlace>[];
    final two = <TrayPlace>[];
    final first = rig.tray.places.listen(one.add);
    final second = rig.tray.places.listen(two.add);
    await settle();
    rig.putAt(TrayPlace.present);
    await settle();
    expect(one, [TrayPlace.absent, TrayPlace.present]);
    expect(two, one);
    await first.cancel();
    await second.cancel();
  });

  test('clicks and choices come through', () async {
    await rig.tray.present(picture);
    int clicks = 0;
    final chosen = <String>[];
    final first = rig.tray.clicks.listen((_) => clicks++);
    final second = rig.tray.selections.listen(chosen.add);
    rig.click();
    rig.choose('mode.rule');
    await settle();
    expect(clicks, 1);
    expect(chosen, ['mode.rule']);
    await first.cancel();
    await second.cancel();
  });

  test('nothing is presented once it was dismissed', () async {
    await rig.tray.present(picture);
    expect(await rig.tray.dismiss(), isTrue);
    await expectLater(rig.tray.present(picture), failsWith('tray.dismissed'));
    rig.tray.setSpeed((up: '0', down: '0'));
    expect(rig.shown, isNull);
  });
}

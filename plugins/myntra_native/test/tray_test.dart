import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/src/bridge/api/tray.dart' as wire;
import 'package:myntra_native/src/real/tray.dart';
import 'package:myntra_native/testing.dart';

import 'contract/tray.dart';
import 'support.dart';

void main() {
  final system = _Wire()..install();

  group('fake', () => trayContract(_FakeRig.new));
  group('real', () => trayContract(() => _RealRig(system)));

  test('nothing listens before the tray is used', () async {
    final rig = _RealRig(system);
    rig.tray
      ..clicks
      ..selections
      ..setSpeed(null);
    expect(system.hasListener, isFalse);
    await rig.tray.present(picture);
    expect(system.hasListener, isTrue);
  });
}

final class _FakeRig implements TrayRig {
  @override
  final FakeTray tray = FakeTray();

  @override
  TrayPicture? get shown => tray.picture;

  @override
  void putAt(TrayPlace place) => tray.place = place;

  @override
  void click() => tray.click();

  @override
  void choose(String id) => tray.choose(id);
}

final class _RealRig implements TrayRig {
  _RealRig(this._system) {
    _system.reset();
  }

  final _Wire _system;

  @override
  final TrayControl tray = RealTray();

  @override
  TrayPicture? get shown => _system.picture?.opened;

  @override
  void putAt(TrayPlace place) => _system.events.add(
    wire.TrayEvent(
      kind: wire.TrayEventKind.placeChanged,
      place: wire.TrayPlace.values.byName(place.name),
    ),
  );

  @override
  void click() => _system.events.add(
    const wire.TrayEvent(kind: wire.TrayEventKind.clicked),
  );

  @override
  void choose(String id) => _system.events.add(
    wire.TrayEvent(kind: wire.TrayEventKind.selected, id: id),
  );
}

final class _Wire extends PlayedWire {
  StreamController<wire.TrayEvent> events = StreamController();
  wire.TrayPicture? picture;

  bool get hasListener => events.hasListener;

  void reset() {
    unawaited(events.close());
    events = StreamController();
    picture = null;
  }

  @override
  Stream<wire.TrayEvent> crateApiTrayTrayEvents() => events.stream;

  @override
  Future<wire.TrayOutcome> crateApiTrayTrayPresent({
    required wire.TrayPicture picture,
  }) async {
    this.picture = picture;
    return wire.TrayOutcome.shown;
  }

  @override
  void crateApiTrayTraySetSpeed({wire.TraySpeed? speed}) {}

  @override
  Future<bool> crateApiTrayTrayDismiss() async {
    picture = null;
    return true;
  }
}

extension on wire.TrayPicture {
  TrayPicture get opened => TrayPicture(
    icon: iconFile,
    label: label,
    template: template,
    speed: switch (speed) {
      final speed? => (up: speed.up, down: speed.down),
      null => null,
    },
    rows: [for (final row in rows) row.opened],
  );
}

extension on wire.TrayRow {
  TrayRow get opened => TrayRow(
    id,
    label,
    kind: TrayRowKind.values.byName(kind.name),
    shortcut: shortcut,
    enabled: enabled,
    ticked: ticked,
    runs: Runs.values.byName(runs.name),
    children: [for (final child in children) child.opened],
  );
}

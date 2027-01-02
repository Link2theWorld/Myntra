import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/common.dart';
import '../api/tray.dart';
import '../bridge/api/tray.dart' as wire;
import '../streams.dart';
import 'wire.dart';

final class RealTray implements TrayControl {
  /// A Mac and Windows always have somewhere to show it.
  final _places = Latest(
    defaultTargetPlatform == TargetPlatform.linux
        ? TrayPlace.unknown
        : TrayPlace.present,
  );
  final _clicks = StreamController<void>.broadcast();
  final _selections = StreamController<String>.broadcast();
  late final _events = Tap(wire.trayEvents, _onEvent);
  bool _isDismissed = false;

  void _onEvent(wire.TrayEvent event) {
    switch (event) {
      case wire.TrayEvent(kind: wire.TrayEventKind.clicked):
        _clicks.add(null);
      case wire.TrayEvent(kind: wire.TrayEventKind.selected, :final id?):
        _selections.add(id);
      case wire.TrayEvent(kind: wire.TrayEventKind.placeChanged, :final place?):
        final now = TrayPlace.values.byName(place.name);
        if (now != _places.value) {
          _places.add(now);
        }
      default:
    }
  }

  @override
  Future<TrayOutcome> present(TrayPicture picture) async {
    if (_isDismissed) {
      throw const NativeFailure(FailureKind.closed, 'tray.dismissed');
    }
    _events.open();
    final outcome = await ask(() => wire.trayPresent(picture: picture.sealed));
    return TrayOutcome.values.byName(outcome.name);
  }

  @override
  void setSpeed(TraySpeed? speed) {
    if (!_isDismissed) {
      wire.traySetSpeed(speed: speed?.sealed);
    }
  }

  @override
  Future<bool> dismiss() {
    _isDismissed = true;
    return ask(wire.trayDismiss);
  }

  @override
  TrayPlace get place => _places.value!;

  @override
  Stream<TrayPlace> get places {
    _events.open();
    return _places.stream;
  }

  @override
  Stream<void> get clicks => _clicks.stream;

  @override
  Stream<String> get selections => _selections.stream;
}

extension on TraySpeed {
  wire.TraySpeed get sealed => wire.TraySpeed(up: up, down: down);
}

extension on TrayPicture {
  wire.TrayPicture get sealed => wire.TrayPicture(
    iconFile: icon,
    template: template,
    label: label,
    speed: speed?.sealed,
    rows: [for (final row in rows) row.sealed],
  );
}

extension on TrayRow {
  wire.TrayRow get sealed => wire.TrayRow(
    id: id,
    kind: wire.TrayRowKind.values.byName(kind.name),
    label: label,
    shortcut: shortcut,
    enabled: enabled,
    ticked: ticked,
    runs: runs.sealed,
    children: [for (final child in children) child.sealed],
  );
}

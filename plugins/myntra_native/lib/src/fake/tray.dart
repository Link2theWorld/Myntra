import 'dart:async';

import '../api/common.dart';
import '../api/tray.dart';
import '../streams.dart';
import 'part.dart';

final class FakeTray extends FakePart implements TrayControl {
  FakeTray({TrayPlace place = TrayPlace.present}) : _places = Latest(place);

  final Latest<TrayPlace> _places;
  final _clicks = StreamController<void>.broadcast();
  final _selections = StreamController<String>.broadcast();

  /// What a click, or a [TrayRow.runs], does to the window before anybody is told.
  void Function(Runs runs)? runs;

  TrayPicture? picture;
  TraySpeed? speed;
  TrayOutcome outcome = TrayOutcome.shown;
  bool isDismissed = false;

  @override
  Future<TrayOutcome> present(TrayPicture picture) => act('present', () {
    if (isDismissed) {
      throw const NativeFailure(FailureKind.closed, 'tray.dismissed');
    }
    final names = <String>{};
    for (final row in _rows(picture.rows)) {
      if (row.kind != TrayRowKind.line &&
          (row.id.isEmpty || !names.add(row.id))) {
        throw NativeFailure(
          FailureKind.invalid,
          'tray.row-name',
          detail: row.id,
        );
      }
    }
    this.picture = picture;
    speed = picture.speed;
    return outcome;
  });

  @override
  void setSpeed(TraySpeed? speed) {
    calls.add('setSpeed');
    if (!isDismissed) {
      this.speed = speed;
    }
  }

  @override
  Future<bool> dismiss() {
    isDismissed = true;
    return act('dismiss', () {
      picture = null;
      speed = null;
      return true;
    });
  }

  @override
  TrayPlace get place => _places.value!;

  set place(TrayPlace place) => _places.add(place);

  @override
  Stream<TrayPlace> get places => _places.stream;

  @override
  Stream<void> get clicks => _clicks.stream;

  @override
  Stream<String> get selections => _selections.stream;

  void click() {
    runs?.call(Runs.showWindow);
    _clicks.add(null);
  }

  /// As a click on that row, which has to be there and enabled.
  void choose(String id) {
    final row = _rows(picture?.rows ?? const []).singleWhere(
      (row) => row.id == id,
      orElse: () => throw StateError('no row $id in the tray'),
    );
    if (!row.enabled) {
      throw StateError('the row $id is disabled');
    }
    runs?.call(row.runs);
    _selections.add(id);
  }

  Iterable<TrayRow> _rows(List<TrayRow> rows) sync* {
    for (final row in rows) {
      yield row;
      yield* _rows(row.children);
    }
  }
}

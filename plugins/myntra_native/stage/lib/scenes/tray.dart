import 'dart:async';

import 'package:myntra_native/myntra_native.dart';

import '../scene.dart';

final class TrayScene extends Scene {
  TrayScene(super.native, super.report);

  final _heard = <String>[];

  TrayControl get _tray => native.tray;

  @override
  Map<String, Act> get acts => {
    'present': (order) async => (await _tray.present(_read(order))).name,
    // Goes on with the next order at once, and reports how it ended.
    'push': (order) {
      _tray
          .present(_read(order))
          .then(
            (outcome) => report('tray.pushed', {'outcome': outcome.name}),
            onError: (Object error) =>
                report('tray.pushed', {'failure': '$error'}),
          );
      return null;
    },
    'speed': (order) => _tray.setSpeed(_speed(order)),
    'dismiss': (_) => _tray.dismiss(),
    'place': (_) => _tray.place.name,
    'listen': (_) {
      void hear(String what) {
        _heard.add(what);
        report('tray.heard', {'what': what});
      }

      _tray.clicks.listen((_) => hear('a click'));
      _tray.selections.listen(hear);
      _tray.places.listen((place) => report('tray.place', {'is': place.name}));
      return null;
    },
    // All the clicks and choices since the last time this was asked.
    'heard': (_) {
      final heard = [..._heard];
      _heard.clear();
      return heard;
    },
    // Keeps the interface from doing anything else, soon after the answer.
    'block': (order) {
      Timer(const Duration(milliseconds: 100), () {
        final watch = Stopwatch()..start();
        while (watch.elapsedMilliseconds < (order['milliseconds'] as int)) {}
      });
      return null;
    },
    'gap': (order) => _longestGap(order['milliseconds'] as int),
  };

  /// How long the interface stood still at the most, in microseconds.
  Future<int> _longestGap(int milliseconds) {
    final longest = Completer<int>();
    final watch = Stopwatch()..start();
    int last = 0;
    int gap = 0;
    Timer.periodic(const Duration(milliseconds: 1), (timer) {
      final now = watch.elapsedMicroseconds;
      gap = now - last > gap ? now - last : gap;
      last = now;
      if (now > milliseconds * 1000) {
        timer.cancel();
        longest.complete(gap);
      }
    });
    return longest.future;
  }

  TrayPicture _read(Json order) => TrayPicture(
    icon: order['icon'] as String,
    label: order['label'] as String? ?? 'Myntra Stage',
    template: order['template'] as bool? ?? false,
    speed: _speed(order),
    rows: _rows(order['rows']) ?? const [TrayRow('quit', 'Quit')],
  );

  TraySpeed? _speed(Json order) => switch (order) {
    {'up': final String up, 'down': final String down} => (up: up, down: down),
    _ => null,
  };

  List<TrayRow>? _rows(Object? rows) => (rows as List<Object?>?)
      ?.cast<Json>()
      .map(
        (row) => TrayRow(
          row['id'] as String? ?? '',
          row['label'] as String? ?? '',
          kind: TrayRowKind.values.byName(row['kind'] as String? ?? 'plain'),
          shortcut: row['shortcut'] as String?,
          enabled: row['enabled'] as bool? ?? true,
          ticked: row['ticked'] as bool? ?? false,
          runs: Runs.values.byName(row['runs'] as String? ?? 'notifyOnly'),
          children: _rows(row['children']) ?? const [],
        ),
      )
      .toList();
}

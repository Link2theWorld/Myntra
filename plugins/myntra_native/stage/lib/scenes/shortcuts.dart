import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:myntra_native/myntra_native.dart';

import '../scene.dart';

final class ShortcutsScene extends Scene {
  ShortcutsScene(super.native, super.report);

  final _heard = <String>[];
  List<String>? _typed;

  GlobalShortcuts get _shortcuts => native.shortcuts;

  @override
  Map<String, Act> get acts => {
    'listen': (_) {
      native.log
          .where((line) => line.block == 'shortcuts')
          .listen((line) => stderr.writeln('  ${line.text}'));
      _shortcuts.presses.listen((id) {
        _heard.add(id);
        report('shortcuts.pressed', {'id': id});
      });
      return null;
    },
    // All the presses since the last time this was asked.
    'heard': (_) {
      final heard = [..._heard];
      _heard.clear();
      return heard;
    },
    // What went down since in our own window, without what is only held.
    'typed': (_) {
      final typed = _typed;
      if (typed == null) {
        HardwareKeyboard.instance.addHandler(_type);
      }
      _typed = [];
      return typed;
    },
    'apply': (order) async {
      final results = await _shortcuts.apply(_list(order['wanted']));
      return [
        for (final result in results)
          {
            'id': result.id,
            'problem': result.problem?.name,
            'osCode': result.osCode,
            'shownAs': result.shownAs,
          },
      ];
    },
    'check': (order) async => (await _shortcuts.check(_read(order)))?.name,
    'keyLabels': (_) async {
      final labels = await _shortcuts.keyLabels();
      return {
        for (final MapEntry(:key, :value) in labels.entries) '$key': value,
      };
    },
    // Applies the two lists in turn, and says in microseconds what that took and how
    // long the interface stood still, as often without it as with it.
    'churn': (order) async {
      final lists = [_list(order['one']), _list(order['other'])];
      final rounds = order['rounds'] as int;
      final took = <int>[];
      final (stood, stoodAlone) = (<int>[], <int>[]);
      Future<void> pause() =>
          Future<void>.delayed(const Duration(milliseconds: 20));
      for (int round = 0; round < rounds; round++) {
        final gap = await _longestGap(() async {
          final watch = Stopwatch()..start();
          await _shortcuts.apply(lists[round % 2]);
          took.add(watch.elapsedMicroseconds);
          await pause();
        });
        stood.add(gap);
        stoodAlone.add(await _longestGap(pause));
      }
      return {
        for (final (name, times) in [
          ('took', took),
          ('stood', stood),
          ('stoodAlone', stoodAlone),
        ])
          name: _spread(times),
      };
    },
  };

  /// The one in the middle, the slow one of twenty and the worst.
  static List<int> _spread(List<int> times) {
    times.sort();
    return [
      times[times.length ~/ 2],
      times[times.length * 19 ~/ 20],
      times.last,
    ];
  }

  bool _type(KeyEvent event) {
    if (event is KeyDownEvent && event.logicalKey.keyId < 0x7f) {
      _typed?.add(event.logicalKey.keyLabel);
    }
    return false;
  }

  List<Shortcut> _list(Object? wanted) => [
    for (final order in wanted! as List) _read(order as Json),
  ];

  Shortcut _read(Json order) => Shortcut(
    order['id']! as String,
    usbKey: order['key']! as int,
    modifiers: {
      for (final name in order['modifiers']! as List)
        ShortcutModifier.values.byName(name as String),
    },
    description: order['description'] as String? ?? '${order['id']}',
    runs: Runs.values.byName(order['runs'] as String? ?? 'notifyOnly'),
  );

  Future<int> _longestGap(Future<void> Function() work) async {
    final watch = Stopwatch()..start();
    int longest = 0;
    bool isDone = false;
    unawaited(work().whenComplete(() => isDone = true));
    while (!isDone) {
      watch.reset();
      await Future<void>.delayed(Duration.zero);
      if (watch.elapsedMicroseconds > longest) {
        longest = watch.elapsedMicroseconds;
      }
    }
    return longest;
  }
}

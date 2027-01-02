import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/desktop/window/placement_keeper.dart';
import 'package:fl_clash/desktop/window/placement_record.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

Map<String, Object?> _parsed(String json) =>
    jsonDecode(json) as Map<String, Object?>;

void main() {
  group('a record', () {
    test('of every older version can be read', () {
      const size = Size(500, 900);
      final cases = {
        '{"width":500,"height":900.0,"left":-1200,"top":40.5,"scale":1.5}':
            const SavedPlacement(
              size: size,
              topLeft: Offset(-1200, 40.5),
              scale: 1.5,
            ),
        // A Mac never wrote a place.
        '{"width":500.0,"height":900.0,"left":null,"top":null}':
            const SavedPlacement(size: size),
        '{"width":500.0,"height":900.0,"left":3}': const SavedPlacement(
          size: size,
        ),
        '{"width":500,"height":900,"scale":0,"maximized":true}':
            const SavedPlacement(size: size, maximized: true),
      };
      for (final MapEntry(key: json, value: placement) in cases.entries) {
        expect(readPlacementRecord(_parsed(json)), placement, reason: json);
      }
    });

    test('without a usable size is none', () {
      expect(readPlacementRecord(null), isNull);
      for (final json in [
        '{}',
        '{"width":0,"height":0}',
        '{"width":-4,"height":900}',
        '{"width":"500","height":900}',
      ]) {
        expect(readPlacementRecord(_parsed(json)), isNull, reason: json);
      }
    });

    test('comes back as it was written', () {
      const placement = SavedPlacement(
        size: Size(500, 900),
        topLeft: Offset(-20, 30),
        scale: 1.25,
        maximized: true,
      );
      final record = _parsed(jsonEncode(writePlacementRecord(placement)));
      expect(readPlacementRecord(record), placement);
    });

    test('keeps the place on a desktop that does not tell it', () {
      const before = {
        'width': 800.0,
        'height': 600.0,
        'left': 10.0,
        'top': 20.0,
        'scale': null,
        'later': 'field',
      };
      const now = SavedPlacement(size: Size(500, 900));
      expect(writePlacementRecord(now, before: before), {
        ...before,
        'width': 500.0,
        'height': 900.0,
        'maximized': false,
      });
    });

    test('is left alone by a size that makes no sense', () {
      const before = {'width': 800.0, 'height': 600.0};
      for (final size in const [
        Size.zero,
        Size(double.nan, 600),
        Size(800, double.infinity),
        Size(-800, 600),
      ]) {
        final after = writePlacementRecord(
          SavedPlacement(size: size),
          before: before,
        );
        expect(after, same(before));
      }
    });
  });

  group('the keeper', () {
    late FakeWindow window;
    late List<double> saved;
    late Completer<void> disk;
    late bool isFull;
    late PlacementKeeper keeper;

    setUp(() {
      window = FakeWindow();
      saved = [];
      disk = Completer()..complete();
      isFull = false;
      keeper = PlacementKeeper(
        window: window,
        save: (placement) async {
          await disk.future;
          if (isFull) {
            throw StateError('full');
          }
          saved.add(placement.size.width);
        },
        onError: (_, _) => saved.add(-1),
      );
    });

    void moveTo(double width) =>
        window.change(bounds: Rect.fromLTWH(0, 0, width, 500));

    test('saves at once, and only the last place while it is busy', () async {
      disk = Completer();
      moveTo(1);
      await pumpEventQueue();
      moveTo(2);
      moveTo(3);
      await pumpEventQueue();
      disk.complete();
      await pumpEventQueue();
      expect(saved, [1, 3]);
    });

    test('goes on after a disk that was full', () async {
      isFull = true;
      moveTo(1);
      await pumpEventQueue();
      isFull = false;
      moveTo(2);
      await pumpEventQueue();
      expect(saved, [-1, 2]);
    });

    test('saves nothing once it is closed', () async {
      disk = Completer();
      moveTo(1);
      await pumpEventQueue();
      moveTo(2);
      await pumpEventQueue();
      bool isClosed = false;
      unawaited(keeper.close().then((_) => isClosed = true));
      await pumpEventQueue();
      expect(isClosed, isFalse, reason: 'one is still on its way');
      disk.complete();
      await pumpEventQueue();
      moveTo(3);
      await pumpEventQueue();
      expect(isClosed, isTrue);
      expect(saved, [1]);
    });
  });
}

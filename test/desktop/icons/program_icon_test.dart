import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/desktop/icons/app_icon_shelf.dart';
import 'package:fl_clash/desktop/icons/program_icon.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9'
  'awAAAABJRU5ErkJggg==',
);

void main() {
  late Directory folder;
  late FakeIcons icons;
  late DateTime now;
  late AppIconShelf shelf;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('icons');
    icons = FakeIcons();
    now = DateTime(2027);
    shelf = AppIconShelf(icons, pixels: () => 104, now: () => now);
  });

  tearDown(() => folder.deleteSync(recursive: true));

  String write(String name) {
    final file = File('${folder.path}/$name')..writeAsBytesSync(_png);
    return file.path;
  }

  Future<void> show(
    WidgetTester tester,
    String program, {
    bool showsGeneral = true,
  }) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        children: [
          ProgramIcon(
            shelf: shelf,
            program: program,
            extent: 24,
            showsGeneral: showsGeneral,
            standIn: (_) => const Text('A'),
          ),
          const Text('name'),
        ],
      ),
    ),
  );

  final standIn = find.text('A');

  String? shown(WidgetTester tester) {
    final images = tester.widgetList<Image>(find.byType(Image));
    return switch (images.firstOrNull?.image) {
      FileImage(:final file) => file.path,
      _ => null,
    };
  }

  testWidgets('nothing moves when the icon comes', (tester) async {
    final file = write('a.png');
    icons
      ..icons['/bin/a'] = (kind: AppIconKind.own, file: file)
      ..delay = const Duration(seconds: 1);
    await show(tester, '/bin/a');
    final place = tester.getRect(find.text('name'));
    expect(place.left, 24);
    expect(standIn, findsNothing);
    expect(shown(tester), isNull);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(shown(tester), file);
    expect(tester.getRect(find.text('name')), place);
  });

  testWidgets('a program without an icon has the stand-in', (tester) async {
    icons.icons['/bin/a'] = (kind: AppIconKind.none, file: null);
    await show(tester, '/bin/a');
    await tester.pump();
    expect(standIn, findsOneWidget);
  });

  testWidgets('the general icon can be told from one of its own', (
    tester,
  ) async {
    final file = write('general.png');
    icons.fallback = (kind: AppIconKind.generic, file: file);
    await show(tester, '/bin/a');
    await tester.pump();
    expect(shown(tester), file);
    await show(tester, '/bin/a', showsGeneral: false);
    expect(shown(tester), isNull);
    expect(standIn, findsOneWidget);
  });

  testWidgets('an icon that cannot be read has the stand-in until it can', (
    tester,
  ) async {
    final file = write('a.png');
    icons
      ..icons['/bin/a'] = (kind: AppIconKind.own, file: file)
      ..failNext();
    await show(tester, '/bin/a');
    await tester.pump();
    expect(standIn, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await show(tester, '/bin/a');
    await tester.pump();
    expect(shown(tester), file);
  });

  testWidgets('a failure leaves the icon that was known', (tester) async {
    final file = write('a.png');
    icons.icons['/bin/a'] = (kind: AppIconKind.own, file: file);
    await shelf.find('/bin/a');
    now = now.add(const Duration(minutes: 1));
    icons.failNext();
    await show(tester, '/bin/a');
    expect(shown(tester), file);
    await tester.pump();
    expect(shown(tester), file);
    expect(icons.calls, hasLength(2));
  });

  testWidgets('a page opened again shows the old icon, then the new one', (
    tester,
  ) async {
    final [before, after] = [write('before.png'), write('after.png')];
    icons.icons['/bin/a'] = (kind: AppIconKind.own, file: before);
    await show(tester, '/bin/a');
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    icons
      ..icons['/bin/a'] = (kind: AppIconKind.own, file: after)
      ..delay = const Duration(milliseconds: 10);
    now = now.add(const Duration(minutes: 1));
    await show(tester, '/bin/a');
    expect(shown(tester), before);
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump();
    expect(shown(tester), after);
  });

  testWidgets('another program in the same place has its own', (tester) async {
    final [a, b] = [write('a.png'), write('b.png')];
    icons
      ..icons['/bin/a'] = (kind: AppIconKind.own, file: a)
      ..icons['/bin/b'] = (kind: AppIconKind.own, file: b)
      ..delay = const Duration(seconds: 1);
    await show(tester, '/bin/a');
    await show(tester, '/bin/b');
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(shown(tester), b);
  });

  testWidgets('a file that is gone is asked for once more', (tester) async {
    final file = '${folder.path}/gone.png';
    icons.icons['/bin/a'] = (kind: AppIconKind.own, file: file);

    Future<void> read() async {
      for (int turn = 0; turn < 8; turn++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
    }

    await show(tester, '/bin/a');
    await read();
    expect(standIn, findsOneWidget);
    expect(icons.calls, hasLength(2));

    await tester.pumpWidget(const SizedBox());
    await show(tester, '/bin/a');
    write('gone.png');
    await read();
    expect(standIn, findsNothing);
    expect(shown(tester), file);
  });
}

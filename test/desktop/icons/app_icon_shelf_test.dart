import 'package:fl_clash/desktop/icons/app_icon_shelf.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

const AppIcon _first = (kind: AppIconKind.own, file: '/cache/1.png');
const AppIcon _second = (kind: AppIconKind.own, file: '/cache/2.png');

void main() {
  late FakeIcons icons;
  late DateTime now;
  late int pixels;
  late AppIconShelf shelf;

  setUp(() {
    icons = FakeIcons()..icons['/bin/a'] = _first;
    now = DateTime(2027);
    pixels = 104;
    shelf = AppIconShelf(icons, pixels: () => pixels, now: () => now);
  });

  void wait(Duration duration) => now = now.add(duration);

  test('one file serves every screen', () {
    expect(appIconPixels([1, 2, 1.5]), 104);
    expect(appIconPixels([1.25]), 65);
    expect(appIconPixels([]), 52);
    expect(appIconPixels([8]), 256);
  });

  test('a letter is as large as the icons of the system look', () {
    expect(appIconVisibleShare(TargetPlatform.macOS), 0.805);
    expect(appIconVisibleShare(TargetPlatform.linux), 0.875);
    expect(appIconVisibleShare(TargetPlatform.windows), 1);
  });

  test('many rows with one program are one question', () async {
    expect(shelf.known('/bin/a'), isNull);
    final found = await Future.wait([
      for (int row = 0; row < 50; row++) shelf.find('/bin/a', pid: row),
    ]);
    expect(found, everyElement(_first));
    expect(await shelf.find('/bin/a'), _first);
    expect(shelf.known('/bin/a', pid: 7), _first);
    expect(icons.calls, hasLength(1));
  });

  test('a page that is opened again has the new icon', () async {
    await shelf.find('/bin/a');
    icons.icons['/bin/a'] = _second;
    wait(const Duration(seconds: 3));
    expect(shelf.known('/bin/a'), _first);
    expect(await shelf.find('/bin/a'), _second);
    expect(shelf.known('/bin/a'), _second);
  });

  test('a denser screen asks for a larger icon', () async {
    await shelf.find('/bin/a');
    pixels = 156;
    await shelf.find('/bin/a');
    expect(icons.calls, hasLength(2));
  });

  test('a failure is thrown and not remembered', () async {
    await shelf.find('/bin/a');
    wait(const Duration(seconds: 3));
    icons.failNext();
    await expectLater(shelf.find('/bin/a'), throwsA(isA<NativeFailure>()));
    expect(shelf.known('/bin/a'), _first);
    expect(await shelf.find('/bin/a'), _first);
    expect(icons.calls, hasLength(3));
  });

  test('a clock that was set back holds nothing up', () async {
    await shelf.find('/bin/a');
    wait(const Duration(days: -1));
    await shelf.find('/bin/a');
    expect(icons.calls, hasLength(2));
  });

  test('two Flatpak apps with the same path are two programs', () async {
    await shelf.find('/app/bin/main', pid: 1);
    expect(shelf.known('/app/bin/main', pid: 2), isNull);
    await shelf.find('/app/bin/main', pid: 2);
    await shelf.find('/app/bin/main', pid: 1);
    expect(icons.calls, hasLength(2));
  });

  test('the ones known longest are forgotten first', () async {
    for (int index = 0; index < 600; index++) {
      await shelf.find('/bin/$index');
    }
    expect(shelf.known('/bin/0'), isNull);
    expect(shelf.known('/bin/87'), isNull);
    expect(shelf.known('/bin/88'), isNotNull);
    expect(shelf.known('/bin/599'), isNotNull);
  });
}

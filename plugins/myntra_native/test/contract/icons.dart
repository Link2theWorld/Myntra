import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import '../support.dart';

abstract class IconsRig {
  AppIcons get icons;
  void put(String program, AppIcon icon);
  void failNext(String code);
}

void iconsContract(IconsRig Function() make) {
  late IconsRig rig;

  setUp(() => rig = make());

  test('an icon of its own, the general one and none are told apart', () async {
    rig
      ..put('/bin/own', (kind: AppIconKind.own, file: '/cache/own.png'))
      ..put('', (kind: AppIconKind.generic, file: '/cache/general.png'))
      ..put('/bin/none', (kind: AppIconKind.none, file: null));
    Future<AppIcon> find(String program) => rig.icons.find(program, pixels: 64);
    expect(await find('/bin/own'), (
      kind: AppIconKind.own,
      file: '/cache/own.png',
    ));
    expect((await find('')).kind, AppIconKind.generic);
    expect((await find('/bin/none')).file, isNull);
  });

  test('a program that is updated has its new icon', () async {
    rig.put('/bin/own', (kind: AppIconKind.own, file: '/cache/1.png'));
    expect((await rig.icons.find('/bin/own', pixels: 64)).file, '/cache/1.png');
    rig.put('/bin/own', (kind: AppIconKind.own, file: '/cache/2.png'));
    expect(
      (await rig.icons.find('/bin/own', pid: 7, pixels: 64)).file,
      '/cache/2.png',
    );
  });

  test('an icon that could not be read is not one that is missing', () async {
    rig
      ..put('/bin/own', (kind: AppIconKind.own, file: '/cache/own.png'))
      ..failNext('icons.unreadable');
    await expectLater(
      rig.icons.find('/bin/own', pixels: 64),
      failsWith('icons.unreadable'),
    );
    expect(
      (await rig.icons.find('/bin/own', pixels: 64)).kind,
      AppIconKind.own,
    );
  });
}

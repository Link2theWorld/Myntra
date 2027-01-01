import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/testing.dart';
import 'package:myntra_stage/scene.dart';
import 'package:myntra_stage/scenes.dart';
import 'package:myntra_stage/stage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final answers = <Json>[];
  late FakeNative native;
  late Stage stage;

  setUp(() {
    answers.clear();
    native = FakeNative();
    stage = Stage(native, (line) => answers.add(jsonDecode(line) as Json));
  });

  test('every order gets an answer with its number', () async {
    await stage.take('tray.present {"icon":"/a.png"}');
    await stage.take('proxy.inspect');
    await stage.take('proxy.nothing');
    expect(answers, [
      {'order': 1, 'ok': 'shown'},
      {'order': 2, 'ok': 'notHeld'},
      containsPair('failure', 'stage.order'),
    ]);
    expect(native.tray.picture?.icon, '/a.png');
  });

  test('a failure of the system side keeps its code', () async {
    native.icons.failNext();
    await stage.take('icons.find {"program":""}');
    expect(answers.single, containsPair('failure', 'fake.told'));
  });

  test('what happens by itself is reported', () async {
    await stage.take('network.watch');
    native.network.change(const {});
    await pumpEventQueue();
    expect(
      answers.where((answer) => answer['event'] == 'network.moment'),
      hasLength(3),
    );
  });

  test('every part has a scene', () {
    expect(
      scenes.keys,
      containsAll([
        'channel',
        'helper',
        'icons',
        'launch',
        'network',
        'proxy',
        'shortcuts',
        'tray',
        'window',
      ]),
    );
  });
}

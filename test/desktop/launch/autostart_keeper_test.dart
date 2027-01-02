import 'package:fl_clash/desktop/launch/autostart_keeper.dart';
import 'package:fl_clash/desktop/launch/smart_app_control.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

void main() {
  late FakeLaunch launch;
  late List<AutostartSettings> saved;

  setUp(() {
    launch = FakeLaunch();
    saved = [];
  });

  AutostartKeeper keeper({bool wanted = false, String? writtenVersion}) =>
      AutostartKeeper(
        launch: launch,
        version: '6.0.0',
        settings: (wanted: wanted, writtenVersion: writtenVersion),
        save: (settings) async => saved.add(settings),
      );

  test('it goes once nothing is under way any more', () async {
    final leaving = keeper();
    final turned = leaving.turn(on: true);
    await leaving.dispose();
    await turned;
    expect(launch.autostart, AutostartStatus.on);
    expect(saved, hasLength(1));
  });

  group('at the start', () {
    test('an entry that an update lost is written once more', () async {
      await keeper(wanted: true, writtenVersion: '5.2.0').reconcile();
      expect(launch.autostart, AutostartStatus.on);
      expect(saved, [(wanted: true, writtenVersion: '6.0.0')]);
    });

    test('one that the user took away is not wanted any more', () async {
      final it = keeper(wanted: true, writtenVersion: '6.0.0');
      await it.reconcile();
      expect(launch.autostart, AutostartStatus.off);
      expect(it.status.value, AutostartStatus.off);
      expect(saved, [(wanted: false, writtenVersion: '6.0.0')]);
    });

    test('one that is off in the system shows as off and stays so', () async {
      for (final status in [
        AutostartStatus.turnedOffBySystem,
        AutostartStatus.needsApproval,
      ]) {
        launch.autostart = status;
        final it = keeper(wanted: true, writtenVersion: '5.2.0');
        await it.reconcile();
        expect(launch.autostart, status);
        expect(it.status.value, status);
        expect(saved.last.wanted, isTrue);
      }
      expect(launch.calls.where((call) => call.startsWith('write')), isEmpty);
    });

    test('nothing is saved when nothing changed', () async {
      launch.autostart = AutostartStatus.on;
      await keeper(wanted: true, writtenVersion: '6.0.0').reconcile();
      launch.autostart = AutostartStatus.off;
      await keeper().reconcile();
      launch.autostart = AutostartStatus.unsupported;
      await keeper(wanted: true).reconcile();
      expect(saved, isEmpty);
    });
  });

  group('the switch', () {
    test('turns on what is off in the system', () async {
      launch.autostart = AutostartStatus.turnedOffBySystem;
      final it = keeper(wanted: true, writtenVersion: '6.0.0');
      await it.turn(on: true);
      expect(it.status.value, AutostartStatus.on);
    });

    test('pressed many times comes to rest at the last press', () async {
      launch.delay = const Duration(milliseconds: 1);
      final it = keeper();
      await Future.wait([
        for (int press = 0; press < 21; press++) it.turn(on: press.isEven),
      ]);
      expect(launch.autostart, AutostartStatus.on);
      expect(launch.calls.length, lessThan(3));
      expect(saved.last, (wanted: true, writtenVersion: '6.0.0'));
    });

    test('says when the system refused, and works the next time', () async {
      final it = keeper();
      launch.failNext(
        const NativeFailure(FailureKind.denied, 'launch.autostart'),
      );
      await expectLater(it.turn(on: true), throwsA(isA<NativeFailure>()));
      expect(saved, isEmpty);
      await it.turn(on: true);
      expect(it.status.value, AutostartStatus.on);
      await it.turn(on: false);
      expect(saved.last.wanted, isFalse);
    });

    test('leads to where the user has to allow it', () async {
      launch.whenOn = AutostartStatus.needsApproval;
      await keeper().turn(on: true);
      expect(launch.calls.last, 'openAutostartSettings');
      expect(saved, [(wanted: true, writtenVersion: '6.0.0')]);
    });

    test('follows what happens in the system meanwhile', () async {
      launch.autostart = AutostartStatus.on;
      final it = keeper(wanted: true, writtenVersion: '6.0.0');
      await it.refresh();
      expect(it.status.value, AutostartStatus.on);
      launch.autostart = AutostartStatus.turnedOffBySystem;
      await it.refresh();
      expect(it.status.value, AutostartStatus.turnedOffBySystem);
      expect(saved, isEmpty);
    });
  });

  test('Smart App Control is read from the one value it has', () async {
    const place = (
      r'SYSTEM\CurrentControlSet\Control\CI\Policy',
      'VerifiedAndReputablePolicyState',
    );
    expect(await readSmartAppControl(launch), isNull);
    for (final (state, expected) in [
      (0, SmartAppControl.off),
      (1, SmartAppControl.on),
      (2, SmartAppControl.evaluating),
      (7, null),
    ]) {
      launch.machineDwords[place] = state;
      expect(await readSmartAppControl(launch), expected);
    }
  });
}

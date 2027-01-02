import 'package:fl_clash/desktop/network/network_changes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/testing.dart';

void main() {
  late FakeNetwork network;
  late _Duties duties;
  late NetworkChanges changes;

  setUp(() async {
    network = FakeNetwork();
    duties = _Duties();
    changes = NetworkChanges(watch: network, duties: duties);
    await pumpEventQueue();
  });

  tearDown(() => changes.dispose());

  Future<List<String>> after(
    Set<NetworkCause> causes, {
    bool? online,
    bool? otherVpn,
    bool settles = true,
  }) async {
    duties.done.clear();
    network.change(
      causes,
      online: online,
      otherVpn: otherVpn,
      settles: settles,
    );
    await pumpEventQueue();
    return duties.done;
  }

  test('how it is at the start is no reason to do anything', () async {
    expect(duties.done, isEmpty);
    expect(changes.value, (isOnline: true, hasOtherVpn: false));
  });

  test('without a network from the start it says so', () async {
    final offline = NetworkChanges(
      watch: FakeNetwork(online: false),
      duties: duties,
    );
    await pumpEventQueue();
    expect(offline.value.isOnline, isFalse);
    expect(duties.done, isEmpty);
    offline.dispose();
  });

  test('the Core hears twice, and the exit is checked once', () async {
    expect(await after({.route}), ['core', 'core', 'exit']);
  });

  test('nobody asks the internet before it is over', () async {
    expect(await after({.route}, settles: false), ['core']);
  });

  test('without a network there is nobody to ask, until it is back', () async {
    expect(await after({.link}, online: false), ['core', 'core']);
    expect(changes.value.isOnline, isFalse);
    expect(await after({.dns}), ['core', 'core']);
    expect(await after({.link}, online: true), [
      'core',
      'core',
      'exit',
      'back',
    ]);
    expect(changes.value.isOnline, isTrue);
  });

  test('another VPN and waking up count like another network', () async {
    expect(await after({.otherVpn}, otherVpn: true), ['core', 'core', 'exit']);
    expect(changes.value.hasOtherVpn, isTrue);
    expect(await after({.woke}), ['core', 'core', 'exit']);
  });

  test('it ends when nobody needs it', () async {
    final others = _Duties();
    NetworkChanges(watch: network, duties: others).dispose();
    await after({.route});
    expect(others.done, isEmpty);
  });
}

final class _Duties implements NetworkDuties {
  final done = <String>[];

  @override
  void updateCore() => done.add('core');

  @override
  void checkExitAgain() => done.add('exit');

  @override
  void networkIsBack() => done.add('back');
}

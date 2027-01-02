import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';

import '../support.dart';

abstract class LaunchRig {
  LaunchControl get launch;

  /// The interface has stopped listening, and a start now waits for the end of it.
  bool get isLeaving;
  void openLink(String link);
  set autostart(AutostartStatus status);
}

void launchContract(LaunchRig Function() make) {
  late LaunchRig rig;

  setUp(() => rig = make());

  test('a link waits until somebody accepts it', () async {
    rig.openLink('myntra-concord://pair?code=1');
    final seen = <IncomingLink>[];
    final first = rig.launch.links.listen(seen.add);
    await settle();
    expect(seen.single.uri.host, 'pair');
    await first.cancel();

    final again = <IncomingLink>[];
    final second = rig.launch.links.listen(again.add);
    await settle();
    expect(again.single.uri, seen.single.uri);
    again.single.accept();
    await second.cancel();

    final third = rig.launch.links.listen(seen.add);
    await settle();
    expect(seen, hasLength(1));
    await third.cancel();
  });

  test('a new listener takes over from the one before', () async {
    final before = <IncomingLink>[];
    final after = <IncomingLink>[];
    final first = rig.launch.links.listen(before.add);
    final second = rig.launch.links.listen(after.add);
    await settle();
    rig.openLink('myntra-concord://open');
    await settle();
    expect(before, isEmpty);
    expect(after, hasLength(1));
    await first.cancel();
    await second.cancel();
  });

  test(
    'a link opened again while it waits is heard again, and is one',
    () async {
      final seen = <IncomingLink>[];
      final first = rig.launch.links.listen(seen.add);
      rig
        ..openLink('myntra-concord://open?url=1')
        ..openLink('myntra-concord://open?url=1');
      await settle();
      expect(seen, hasLength(2));
      seen.last.accept();
      await first.cancel();
      final second = rig.launch.links.listen(seen.add);
      await settle();
      expect(seen, hasLength(2));
      await second.cancel();
    },
  );

  test('only the last listener to stop says that it is over', () async {
    final first = rig.launch.links.listen((_) {});
    final second = rig.launch.links.listen((_) {});
    await settle();
    await first.cancel();
    expect(rig.isLeaving, isFalse);
    await second.cancel();
    expect(rig.isLeaving, isTrue);
  });

  test('what the user turned off in the system stays off at a start', () async {
    rig.autostart = AutostartStatus.turnedOffBySystem;
    expect(
      await rig.launch.reconcileAutostart(wanted: true, version: '6.0.0'),
      AutostartStatus.turnedOffBySystem,
    );
    expect(await rig.launch.writeAutostart(true), AutostartStatus.on);
    expect(await rig.launch.readAutostart(), AutostartStatus.on);
    expect(await rig.launch.writeAutostart(false), AutostartStatus.off);
  });

  test('an entry that is gone comes back with an update only', () async {
    Future<AutostartStatus> start(String lastWrittenVersion) =>
        rig.launch.reconcileAutostart(
          wanted: true,
          version: '6.0.0',
          lastWrittenVersion: lastWrittenVersion,
        );
    expect(await start('6.0.0'), AutostartStatus.off);
    expect(await start('5.2.0'), AutostartStatus.on);
  });
}

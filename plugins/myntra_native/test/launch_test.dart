import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:myntra_native/myntra_native.dart';
import 'package:myntra_native/src/bridge/api/launch.dart' as wire;
import 'package:myntra_native/src/real/launch.dart';
import 'package:myntra_native/testing.dart';

import 'contract/launch.dart';
import 'support.dart';

void main() {
  final system = _Wire()..install();

  group('fake', () => launchContract(_FakeRig.new));
  group('real', () => launchContract(() => _RealRig(system)));

  test('a link that is no address is thrown away', () async {
    final rig = _RealRig(system)..openLink('::not a link::');
    final seen = <IncomingLink>[];
    final links = rig.launch.links.listen(seen.add);
    await settle();
    expect(seen, isEmpty);
    expect(system.waiting, isEmpty);
    await links.cancel();
  });

  test(
    'nobody is told of the start before the system has said it all',
    () async {
      system
        ..reset()
        ..openLink('myntra-stage://pair')
        ..isStarting = true;
      RealLaunch? launch;
      final opened = RealLaunch.afterStart().then((now) => launch = now);
      await settle();
      expect(launch, isNull);
      system.endStart();
      await opened;
      final seen = <IncomingLink>[];
      final links = launch!.links.listen(seen.add);
      await settle();
      expect(seen.map((link) => '${link.uri}'), ['myntra-stage://pair']);
      await links.cancel();
    },
  );
}

final class _FakeRig implements LaunchRig {
  @override
  final FakeLaunch launch = FakeLaunch();

  @override
  bool get isLeaving => launch.isLeaving;

  @override
  void openLink(String link) => launch.openLink(Uri.parse(link));

  @override
  set autostart(AutostartStatus status) => launch.autostart = status;
}

final class _RealRig implements LaunchRig {
  _RealRig(this._system) {
    _system.reset();
  }

  final _Wire _system;

  @override
  final LaunchControl launch = RealLaunch();

  @override
  bool get isLeaving => _system.isLeaving;

  @override
  void openLink(String link) => _system.openLink(link);

  @override
  set autostart(AutostartStatus status) => _system.autostart =
      wire.AutostartStatus.values[AutostartStatus.values.indexOf(status)];
}

/// Hands every listener what nobody accepted, as the system side does.
final class _Wire extends PlayedWire {
  final List<wire.IncomingLink> waiting = [];
  wire.AutostartStatus autostart = wire.AutostartStatus.disabled;
  bool isLeaving = false;
  bool isStarting = false;
  void Function(wire.IncomingLink link)? _links;
  int _last = 0;

  void reset() {
    waiting.clear();
    autostart = wire.AutostartStatus.disabled;
    isLeaving = false;
    isStarting = false;
    _links = null;
  }

  void endStart() {
    isStarting = false;
    _links?.call(const wire.IncomingLink(id: 0, url: ''));
  }

  void openLink(String url) {
    var link = waiting.where((link) => link.url == url).firstOrNull;
    if (link == null) {
      link = wire.IncomingLink(id: ++_last, url: url);
      waiting.add(link);
    }
    _links?.call(link);
  }

  @override
  Stream<wire.IncomingLink> crateApiLaunchLaunchLinks() {
    return Stream.multi((listener) {
      isLeaving = false;
      waiting.forEach(listener.add);
      _links = listener.add;
      if (!isStarting) {
        endStart();
      }
    });
  }

  @override
  void crateApiLaunchLaunchAcceptLink({required int id}) {
    isLeaving |= id == 0;
    waiting.removeWhere((link) => link.id == id);
  }

  @override
  Future<wire.AutostartStatus> crateApiLaunchAutostartRead() async => autostart;

  @override
  Future<wire.AutostartStatus> crateApiLaunchAutostartReconcile({
    required wire.AutostartWish wish,
  }) async => switch (autostart) {
    wire.AutostartStatus.disabled
        when wish.lastWrittenVersion == wish.version =>
      autostart,
    wire.AutostartStatus.turnedOffBySystem => autostart,
    _ => await crateApiLaunchAutostartWrite(enabled: wish.enabled),
  };

  @override
  Future<wire.AutostartStatus> crateApiLaunchAutostartWrite({
    required bool enabled,
  }) async => autostart = enabled
      ? wire.AutostartStatus.enabled
      : wire.AutostartStatus.disabled;
}

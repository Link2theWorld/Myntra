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
}

final class _FakeRig implements LaunchRig {
  @override
  final FakeLaunch launch = FakeLaunch();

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
  void openLink(String link) => _system.openLink(link);

  @override
  set autostart(AutostartStatus status) => _system.autostart =
      wire.AutostartStatus.values[AutostartStatus.values.indexOf(status)];
}

/// Hands every listener what nobody accepted, as the system side does.
final class _Wire extends PlayedWire {
  final List<wire.IncomingLink> waiting = [];
  wire.AutostartStatus autostart = wire.AutostartStatus.disabled;
  void Function(wire.IncomingLink link)? _links;

  void reset() {
    waiting.clear();
    _links = null;
  }

  void openLink(String url) {
    final link = wire.IncomingLink(id: waiting.length + 1, url: url);
    waiting.add(link);
    _links?.call(link);
  }

  @override
  Stream<wire.IncomingLink> crateApiLaunchLaunchLinks() {
    return Stream.multi((listener) {
      waiting.forEach(listener.add);
      _links = listener.add;
    });
  }

  @override
  void crateApiLaunchLaunchAcceptLink({required int id}) =>
      waiting.removeWhere((link) => link.id == id);

  @override
  Future<wire.AutostartStatus> crateApiLaunchAutostartRead() async => autostart;

  @override
  Future<wire.AutostartStatus> crateApiLaunchAutostartReconcile({
    required wire.AutostartWish wish,
  }) => crateApiLaunchAutostartWrite(enabled: wish.enabled);

  @override
  Future<wire.AutostartStatus> crateApiLaunchAutostartWrite({
    required bool enabled,
  }) async => autostart == wire.AutostartStatus.turnedOffBySystem
      ? autostart
      : autostart = enabled
            ? wire.AutostartStatus.enabled
            : wire.AutostartStatus.disabled;
}

import 'dart:async';

import '../api/launch.dart';
import 'part.dart';

final class FakeLaunch extends FakePart implements LaunchControl {
  FakeLaunch({this.startedAtLogin = false});

  @override
  final bool startedAtLogin;

  AutostartStatus autostart = AutostartStatus.off;

  /// What turning it on comes to.
  AutostartStatus whenOn = AutostartStatus.on;
  List<String> ownSchemes = const ['myntra-concord'];
  final Map<(String, String), int> machineDwords = {};

  final _unaccepted = <IncomingLink>[];
  MultiStreamController<IncomingLink>? _listener;
  bool isLeaving = false;

  @override
  late final Stream<IncomingLink> links = Stream.multi((listener) {
    _listener?.close();
    _listener = listener;
    isLeaving = false;
    List.of(_unaccepted).forEach(listener.add);
    listener.onCancel = () {
      if (identical(_listener, listener)) {
        _listener = null;
        isLeaving = true;
      }
    };
  });

  /// As when the browser opens it. One that still waits goes out again.
  void openLink(Uri uri) {
    final waiting = _unaccepted.where((link) => link.uri == uri).firstOrNull;
    late final IncomingLink link;
    link = waiting ?? IncomingLink(uri, () => _unaccepted.remove(link));
    if (waiting == null) {
      _unaccepted.add(link);
    }
    _listener?.add(link);
  }

  @override
  Future<AutostartStatus> readAutostart() =>
      act('readAutostart', () => autostart);

  @override
  Future<AutostartStatus> reconcileAutostart({
    required bool wanted,
    required String version,
    String? lastWrittenVersion,
  }) => act(
    'reconcileAutostart $wanted $version',
    () => switch (autostart) {
      AutostartStatus.off when !wanted || lastWrittenVersion == version =>
        autostart,
      AutostartStatus.turnedOffBySystem ||
      AutostartStatus.needsApproval when wanted => autostart,
      _ => _write(wanted),
    },
  );

  @override
  Future<AutostartStatus> writeAutostart(bool enabled) =>
      act('writeAutostart $enabled', () => _write(enabled));

  AutostartStatus _write(bool enabled) => switch (autostart) {
    AutostartStatus.unsupported => autostart,
    _ => autostart = enabled ? whenOn : AutostartStatus.off,
  };

  @override
  Future<void> openAutostartSettings() => act('openAutostartSettings', () {});

  @override
  Future<List<String>> registerSchemes() =>
      act('registerSchemes', () => ownSchemes);

  @override
  Future<void> reveal(String path) => act('reveal $path', () {});

  @override
  Future<int?> readMachineDword(String key, String value) =>
      act('readMachineDword $key $value', () => machineDwords[(key, value)]);
}

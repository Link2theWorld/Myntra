import 'dart:async';

import '../api/launch.dart';
import 'part.dart';

final class FakeLaunch extends FakePart implements LaunchControl {
  FakeLaunch({this.startedAtLogin = false});

  @override
  final bool startedAtLogin;

  AutostartStatus autostart = AutostartStatus.off;
  List<String> ownSchemes = const ['myntra-concord'];
  final Map<(String, String), int> machineDwords = {};

  final _unaccepted = <IncomingLink>[];
  MultiStreamController<IncomingLink>? _listener;

  @override
  late final Stream<IncomingLink> links = Stream.multi((listener) {
    _listener?.close();
    _listener = listener;
    List.of(_unaccepted).forEach(listener.add);
    listener.onCancel = () {
      if (identical(_listener, listener)) {
        _listener = null;
      }
    };
  });

  /// As when the browser opens it.
  void openLink(Uri uri) {
    late final IncomingLink link;
    link = IncomingLink(uri, () => _unaccepted.remove(link));
    _unaccepted.add(link);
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
  }) => act('reconcileAutostart $wanted $version', () => _write(wanted));

  @override
  Future<AutostartStatus> writeAutostart(bool enabled) =>
      act('writeAutostart $enabled', () => _write(enabled));

  AutostartStatus _write(bool enabled) => switch (autostart) {
    AutostartStatus.turnedOffBySystem ||
    AutostartStatus.unsupported => autostart,
    _ => autostart = enabled ? AutostartStatus.on : AutostartStatus.off,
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

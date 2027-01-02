import 'dart:async';

import '../api/launch.dart';
import '../bridge/api/launch.dart' as wire;
import 'wire.dart';

/// In place of the number of a link.
const _noMore = 0;

final class RealLaunch implements LaunchControl {
  MultiStreamController<IncomingLink>? _listener;

  @override
  bool get startedAtLogin => wire.launchStartedAtLogin();

  /// Every listener asks the system side again, which still has what nobody accepted.
  @override
  late final Stream<IncomingLink> links = Stream.multi((listener) {
    _listener?.close();
    _listener = listener;
    final links = wire.launchLinks().listen((link) {
      final uri = Uri.tryParse(link.url);
      if (uri == null) {
        wire.launchAcceptLink(id: link.id);
      } else {
        listener.add(
          IncomingLink(uri, () => wire.launchAcceptLink(id: link.id)),
        );
      }
    });
    listener.onCancel = () {
      if (identical(_listener, listener)) {
        _listener = null;
        wire.launchAcceptLink(id: _noMore);
      }
      return links.cancel();
    };
  });

  @override
  Future<AutostartStatus> readAutostart() => _status(wire.autostartRead);

  @override
  Future<AutostartStatus> reconcileAutostart({
    required bool wanted,
    required String version,
    String? lastWrittenVersion,
  }) => _status(
    () => wire.autostartReconcile(
      wish: wire.AutostartWish(
        enabled: wanted,
        version: version,
        lastWrittenVersion: lastWrittenVersion,
      ),
    ),
  );

  @override
  Future<AutostartStatus> writeAutostart(bool enabled) =>
      _status(() => wire.autostartWrite(enabled: enabled));

  Future<AutostartStatus> _status(
    Future<wire.AutostartStatus> Function() call,
  ) async => switch (await ask(call)) {
    wire.AutostartStatus.enabled => AutostartStatus.on,
    wire.AutostartStatus.disabled => AutostartStatus.off,
    wire.AutostartStatus.turnedOffBySystem => AutostartStatus.turnedOffBySystem,
    wire.AutostartStatus.needsApproval => AutostartStatus.needsApproval,
    wire.AutostartStatus.unsupported => AutostartStatus.unsupported,
  };

  @override
  Future<void> openAutostartSettings() => ask(wire.autostartOpenSettings);

  @override
  Future<List<String>> registerSchemes() => ask(wire.schemesRegister);

  @override
  Future<void> reveal(String path) => ask(() => wire.reveal(path: path));

  @override
  Future<int?> readMachineDword(String key, String value) =>
      ask(() => wire.machineDword(key: key, value: value));
}

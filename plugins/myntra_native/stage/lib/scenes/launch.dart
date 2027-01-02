import 'dart:async';

import 'package:myntra_native/myntra_native.dart';

import '../scene.dart';

final class LaunchScene extends Scene {
  LaunchScene(super.native, super.report);

  StreamSubscription<void>? _links;
  bool _tellsLog = false;

  LaunchControl get _launch => native.launch;

  @override
  Map<String, Act> get acts => {
    'startedAtLogin': (_) => _launch.startedAtLogin,
    // Without `accept` every link stays for the next one who listens.
    'listen': (order) => _listen(accepts: order['accept'] != false),
    'stop': (_) => _links?.cancel(),
    'readAutostart': (_) async => (await _launch.readAutostart()).name,
    'writeAutostart': (order) async =>
        (await _launch.writeAutostart(order['on'] == true)).name,
    'reconcileAutostart': (order) async => (await _launch.reconcileAutostart(
      wanted: order['wanted'] == true,
      version: '6.0.0',
      lastWrittenVersion: order['lastWritten'] as String?,
    )).name,
    'openAutostartSettings': (_) => _launch.openAutostartSettings(),
    'registerSchemes': (_) => _launch.registerSchemes(),
    'reveal': (order) => _launch.reveal(order['path'] as String? ?? ''),
    'dword': (order) => _launch.readMachineDword(
      order['key'] as String? ?? '',
      order['value'] as String? ?? '',
    ),
    'log': (_) => _tellLog(),
    // For a start that nobody can send orders to while it runs.
    'stay': (order) => Future<void>.delayed(
      Duration(milliseconds: order['milliseconds'] as int? ?? 0),
    ),
  };

  void _tellLog() {
    if (!_tellsLog) {
      _tellsLog = true;
      unawaited(
        native.log
            .where((line) => line.block == 'launch')
            .forEach((line) => report('launch.log', {'text': line.text})),
      );
    }
  }

  void _listen({required bool accepts}) {
    unawaited(_links?.cancel());
    _links = _launch.links.listen((link) {
      report('launch.link', {'link': '${link.uri}'});
      if (accepts) {
        link.accept();
      }
    });
  }
}

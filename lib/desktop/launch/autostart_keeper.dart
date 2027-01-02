import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:myntra_native/myntra_native.dart';

/// What the settings keep, with the version that last had its entry in the system.
typedef AutostartSettings = ({bool wanted, String? writtenVersion});

/// The system has the truth about the start at login, and the settings follow it.
final class AutostartKeeper {
  final LaunchControl _launch;
  final String _version;
  final Future<void> Function(AutostartSettings settings) _save;
  final _status = ValueNotifier<AutostartStatus?>(null);
  AutostartSettings _settings;
  Future<void> _turn = Future.value();
  int _wishes = 0;

  AutostartKeeper({
    required LaunchControl launch,
    required String version,
    required AutostartSettings settings,
    required Future<void> Function(AutostartSettings settings) save,
  }) : _launch = launch,
       _version = version,
       _settings = settings,
       _save = save;

  /// For the switch in the settings; null until the system has been asked.
  ValueListenable<AutostartStatus?> get status => _status;

  /// After what is under way, which still has to say how it went.
  Future<void> dispose() => _turn.whenComplete(() => _status.dispose());

  Future<void> reconcile() => _inTurn(() async {
    final status = await _launch.reconcileAutostart(
      wanted: _settings.wanted,
      version: _version,
      lastWrittenVersion: _settings.writtenVersion,
    );
    await _follow(status);
  });

  Future<void> refresh() => _inTurn(() async {
    _status.value = await _launch.readAutostart();
  });

  /// Of several wishes in a row only the last one is carried out.
  Future<void> turn({required bool on}) {
    final wish = ++_wishes;
    return _inTurn(() async {
      if (wish != _wishes) {
        return;
      }
      final status = await _launch.writeAutostart(on);
      await _follow(status);
      if (on && status == AutostartStatus.needsApproval) {
        await _launch.openAutostartSettings();
      }
    });
  }

  /// An entry that the user has taken away in the system is not wanted any more, or the
  /// next update would bring it back.
  Future<void> _follow(AutostartStatus status) async {
    _status.value = status;
    final settings = switch (status) {
      AutostartStatus.on ||
      AutostartStatus.turnedOffBySystem ||
      AutostartStatus.needsApproval => (wanted: true, writtenVersion: _version),
      AutostartStatus.off => (
        wanted: false,
        writtenVersion: _settings.writtenVersion,
      ),
      AutostartStatus.unsupported => _settings,
    };
    if (settings != _settings) {
      _settings = settings;
      await _save(settings);
    }
  }

  /// One that fails does not keep the next from its turn.
  Future<void> _inTurn(Future<void> Function() work) {
    final result = _turn.then((_) => work());
    _turn = result.then((_) {}, onError: (_) {});
    return result;
  }
}

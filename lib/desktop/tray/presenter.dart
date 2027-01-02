import 'dart:async';

import 'package:myntra_native/myntra_native.dart';

import 'icon.dart';
import 'menu.dart';
import 'status.dart';
import 'words.dart';

/// [assets] is what [trayAssetFolder] says.
TrayPicture trayPicture(
  TrayStatus status,
  TrayWords words,
  TraySystem system, {
  required String assets,
  bool isMonochrome = false,
}) {
  final isPlain = isMonochrome && system.hasMonochrome;
  final asset = TrayIcon.of(
    status,
    isMonochrome: isPlain,
  ).asset(system, isMonochrome: isPlain);
  return TrayPicture(
    icon: system.paths.normalize(system.paths.join(assets, asset)),
    template: isPlain,
    label: words.label(status),
    rows: trayRows(status, words),
  );
}

/// Keeps the tray as the last picture says. Call [update] as often as you like: only
/// what is new goes to the system.
final class TrayPresenter {
  TrayPresenter(
    this._tray, {
    required void Function(TrayAction action) onAction,
    required void Function(Object error, StackTrace trace) onFailure,
  }) : _onFailure = onFailure {
    _heard = [
      _tray.clicks.listen((_) => onAction(TrayAction.show)),
      _tray.selections.listen((id) {
        final action = TrayAction.of(id);
        if (action != null) {
          onAction(action);
        }
      }),
    ];
  }

  final TrayControl _tray;
  final void Function(Object error, StackTrace trace) _onFailure;
  late final List<StreamSubscription<void>> _heard;
  TrayPicture? _last;
  TraySpeed? _speed;
  bool _isDismissed = false;

  void update(TrayPicture picture) {
    if (_isDismissed || picture == _last) {
      return;
    }
    _last = picture;
    unawaited(_present(picture));
  }

  Future<void> _present(TrayPicture picture) async {
    try {
      await _tray.present(picture.withSpeed(_speed));
    } on Object catch (error, trace) {
      if (_isDismissed) {
        return;
      }
      // The next update is to try again even if it brings nothing new.
      if (picture == _last) {
        _last = null;
      }
      _onFailure(error, trace);
    }
  }

  void setSpeed(TraySpeed? speed) {
    if (_isDismissed || speed == _speed) {
      return;
    }
    _speed = speed;
    _tray.setSpeed(speed);
  }

  Future<bool> dismiss() async {
    _isDismissed = true;
    for (final heard in _heard) {
      unawaited(heard.cancel());
    }
    return _tray.dismiss();
  }
}

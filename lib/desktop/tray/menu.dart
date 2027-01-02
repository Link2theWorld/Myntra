import 'package:myntra_native/myntra_native.dart';

import 'status.dart';
import 'words.dart';

/// What a row of the menu does. Where one row can mean two things, each has a name of
/// its own: a menu that was opened before the state changed then does what it says or
/// nothing, and never the opposite.
enum TrayAction {
  show('show', showsWindow: true),
  connect('connect'),
  disconnect('disconnect'),
  reconnect('reconnect'),
  abandon('abandon'),
  routeGlobal('route.global'),
  routeChina('route.china'),

  /// Asks first, and so does [exit]. The window has to be there for that.
  pause('pause', showsWindow: true),
  resume('resume'),
  allowDirect('allowDirect'),
  exit('exit', showsWindow: true);

  const TrayAction(this.id, {this.showsWindow = false});

  final String id;
  final bool showsWindow;

  static TrayAction? of(String id) =>
      values.where((action) => action.id == id).firstOrNull;
}

List<TrayRow> trayRows(TrayStatus status, TrayWords words) {
  final recovery = words.recovery(status);
  final hasFailed = status.recovery == TrayRecovery.failed;
  final canPause = status.hasGuard && !status.isStrict;
  final canAllowDirect = !canPause && !status.isConnected && status.isBlocked;
  final (toggle, toggleLabel) = switch (status) {
    _ when hasFailed => (TrayAction.reconnect, words.reconnect),
    _ when !status.isConnected && !status.isRecovering => (
      TrayAction.connect,
      words.connect,
    ),
    _ => (TrayAction.disconnect, words.disconnect),
  };
  return [
    _row(TrayAction.show, words.show, keys: status.showKeys),
    if (recovery != null) TrayRow('recovery', recovery, enabled: false),
    _row(toggle, toggleLabel, keys: status.toggleKeys),
    if (hasFailed && status.isBlocked && !status.isStrict)
      _row(TrayAction.abandon, words.disconnect),
    _line,
    _row(TrayAction.routeGlobal, words.global, isTicked: !status.isChinaDirect),
    _row(
      TrayAction.routeChina,
      words.chinaDirect,
      isTicked: status.isChinaDirect,
    ),
    _line,
    if (canPause)
      _row(
        status.isPaused ? TrayAction.resume : TrayAction.pause,
        words.pause,
        isTicked: status.isPaused,
      ),
    if (canAllowDirect) _row(TrayAction.allowDirect, words.allowDirect),
    if (canPause || canAllowDirect) _line,
    _row(TrayAction.exit, words.exit),
  ];
}

const _line = TrayRow('', '', kind: TrayRowKind.line);

TrayRow _row(TrayAction action, String label, {bool? isTicked, String? keys}) =>
    TrayRow(
      action.id,
      label,
      kind: isTicked == null ? TrayRowKind.plain : TrayRowKind.tick,
      ticked: isTicked ?? false,
      shortcut: keys,
      runs: action.showsWindow ? Runs.showWindow : Runs.notifyOnly,
    );

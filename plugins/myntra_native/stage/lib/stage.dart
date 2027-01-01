import 'dart:async';
import 'dart:convert';

import 'package:myntra_native/myntra_native.dart';

import 'scene.dart';
import 'scenes.dart';

/// Takes one order a line, as `tray.present {"icon":"/a.png"}`, and answers each with
/// one line of JSON: `{"order":1,"ok":…}` or `{"order":1,"failure":"code"}`. What
/// happens by itself comes as `{"event":"tray.clicked"}` in between.
final class Stage {
  Stage(this._native, this._write);

  final MyntraNative _native;
  final void Function(String line) _write;
  final _played = <String, Scene>{};
  int _orders = 0;

  Future<void> take(String line) async {
    final number = ++_orders;
    try {
      _say({'order': number, 'ok': await _play(line)});
    } on NativeFailure catch (failure) {
      _say({
        'order': number,
        'failure': failure.code,
        'kind': failure.kind.name,
        'osCode': failure.osCode,
        'detail': failure.detail,
      });
    } on Object catch (error) {
      _say({'order': number, 'failure': 'stage.order', 'detail': '$error'});
    }
  }

  FutureOr<Object?> _play(String line) {
    final space = line.indexOf(' ');
    final name = space < 0 ? line : line.substring(0, space);
    final order = space < 0 ? const <String, Object?>{} : _read(line, space);
    final [part, act] = name.split('.');
    final scene = _played[part] ??= scenes[part]!(_native, _report);
    return scene.acts[act]!(order);
  }

  Json _read(String line, int space) =>
      jsonDecode(line.substring(space + 1)) as Json;

  void _report(String event, [Json details = const {}]) =>
      _say({'event': event, ...details});

  void _say(Json answer) => _write(jsonEncode(answer));
}

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:myntra_native/myntra_native.dart';

/// The largest an icon is shown anywhere.
const appIconExtent = 52.0;

/// In physical pixels, and for the densest of the screens, so that one file does for all
/// of them.
int appIconPixels(Iterable<double> pixelRatios) =>
    (appIconExtent * pixelRatios.fold(1, max)).ceil().clamp(16, 256);

/// How much of its side the icon of a usual program fills. A letter that stands in for
/// one looks as large with it.
double appIconVisibleShare(TargetPlatform platform) => switch (platform) {
  TargetPlatform.macOS => 0.805,
  TargetPlatform.linux => 0.875,
  _ => 1,
};

/// The icons the interface knows already, so that a list shows them at once. Whoever
/// shows one also asks for it again: that costs little, and a program that was updated
/// in between has its new icon.
final class AppIconShelf {
  AppIconShelf(
    this._icons, {
    required int Function() pixels,
    DateTime Function() now = DateTime.now,
  }) : _pixels = pixels,
       _now = now;

  /// The rows of one page count as one question.
  static const _fresh = Duration(seconds: 2);
  static const _most = 512;

  final AppIcons _icons;
  final int Function() _pixels;
  final DateTime Function() _now;
  final _known = <_Program, _Known>{};
  final _asked = <(_Program, int), Future<AppIcon>>{};

  AppIcon? known(String program, {int? pid}) =>
      _known[_program(program, pid)]?.icon;

  /// Throws when the icon could not be read, and the next one who asks tries again.
  Future<AppIcon> find(String program, {int? pid}) {
    final asked = _program(program, pid);
    final pixels = _pixels();
    final known = _known[asked];
    if (known != null &&
        known.pixels == pixels &&
        _now().difference(known.at).abs() < _fresh) {
      return Future.value(known.icon);
    }
    return _asked[(asked, pixels)] ??= _find(
      asked,
      pixels,
    ).whenComplete(() => unawaited(_asked.remove((asked, pixels))));
  }

  /// For when its file is gone.
  void forget(String program, {int? pid}) =>
      _known.remove(_program(program, pid));

  Future<AppIcon> _find(_Program asked, int pixels) async {
    final icon = await _icons.find(asked.path, pid: asked.pid, pixels: pixels);
    _known
      ..remove(asked)
      ..[asked] = (icon: icon, pixels: pixels, at: _now());
    if (_known.length > _most) {
      _known.remove(_known.keys.first);
    }
    return icon;
  }

  /// Every Flatpak app calls its programs `/app/…`, and only the process tells them
  /// apart. Anywhere else a path is one program, however often it runs.
  static _Program _program(String path, int? pid) =>
      (path: path, pid: path.startsWith('/app/') ? pid : null);
}

typedef _Program = ({String path, int? pid});

typedef _Known = ({AppIcon icon, int pixels, DateTime at});

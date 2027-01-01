import 'dart:async';

import 'package:myntra_native/myntra_native.dart';

/// What goes over the line to whoever looks from outside.
typedef Json = Map<String, Object?>;

typedef Act = FutureOr<Object?> Function(Json order);

/// The orders of one part, and what it reports by itself.
abstract class Scene {
  Scene(this.native, this.report);

  final MyntraNative native;
  final void Function(String event, [Json details]) report;

  /// By the name after the dot, as in `tray.present`.
  Map<String, Act> get acts;
}

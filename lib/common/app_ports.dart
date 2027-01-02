import 'dart:ui' show Brightness, Offset;

import 'package:fl_clash/common/provider_reader.dart';
import 'package:fl_clash/models/models.dart';

abstract interface class WindowPort {
  /// Null unless the window is shown in its normal state: whatever the system
  /// does to a hidden window, as at a sign-in that starts it to the tray, is
  /// not a size the user left.
  Future<WindowProps?> captureNormalGeometry(WindowProps current);

  /// Runs before a shown window hides, while its geometry still records.
  Future<void> Function()? beforeHide;

  /// Has the system draw the window's own frame light or dark.
  Future<void> setBrightness(Brightness brightness);

  Future<void> show();

  Future<void> hide();

  Future<void> minimize();

  Future<void> toggle();

  Future<void> close();

  void forceExit();
}

abstract interface class TrayPort {
  Future<bool> hasHost();

  Future<void> shutdown();

  Future<void> update({
    required TrayState trayState,
    required Traffic traffic,
    required ProviderReader read,
  });
}

abstract interface class NavigationPort {
  List<NavigationItem> getItems({bool openLogs});
}

abstract interface class FileDropPort {
  void add(FileDropTarget target);

  void remove(FileDropTarget target);
}

abstract interface class FileDropTarget {
  bool dragOver(Offset position);

  void dragLeft();

  /// Whether it took [paths], as it may no longer do what [dragOver] said.
  bool drop(Offset position, List<String> paths);
}

WindowPort? windowPort;
TrayPort? trayPort;
NavigationPort? navigationPort;
FileDropPort? fileDropPort;

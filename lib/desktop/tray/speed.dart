import 'package:myntra_native/myntra_native.dart';

import 'status.dart';

const _units = ['B/s', 'KB/s', 'MB/s', 'GB/s', 'TB/s'];

/// Three digits at the most. The Mac makes room for the widest of these once, so a new
/// form of them has to go into `plugins/myntra_native/rust/src/tray/macos/speed.rs`.
String traySpeedText(int bytesPerSecond) {
  double value = bytesPerSecond.toDouble();
  int unit = 0;
  while (value.round() >= 1000 && unit < _units.length - 1) {
    value /= 1024;
    unit++;
  }
  final hasFraction = unit > 0 && value < 99.95;
  return '${value.toStringAsFixed(hasFraction ? 1 : 0)} ${_units[unit]}';
}

TraySpeed? traySpeed(
  TrayStatus status,
  TraySystem system, {
  required bool isWanted,
  required int up,
  required int down,
}) => system.showsSpeed && isWanted && status.isConnected
    ? (up: traySpeedText(up), down: traySpeedText(down))
    : null;

enum TrafficNeed { nothing, speed, everything }

TrafficNeed trafficNeed(
  TrayStatus status,
  TraySystem system, {
  required bool isWindowVisible,
  required bool isSpeedWanted,
}) {
  if (isWindowVisible) {
    return TrafficNeed.everything;
  }
  return system.showsSpeed && isSpeedWanted && status.isConnected
      ? TrafficNeed.speed
      : TrafficNeed.nothing;
}

import 'dart:ui';

import 'package:myntra_native/myntra_native.dart';

/// `windowGeometry` as it is in the preferences. Older versions read it too, so the
/// fields keep their meaning and `maximized` is the only new one.
SavedPlacement? readPlacementRecord(Map<String, Object?>? record) {
  final width = _length(record?['width']);
  final height = _length(record?['height']);
  if (width == null || height == null) {
    return null;
  }
  final left = _number(record?['left']);
  final top = _number(record?['top']);
  return SavedPlacement(
    size: Size(width, height),
    topLeft: left != null && top != null ? Offset(left, top) : null,
    scale: _length(record?['scale']),
    maximized: record?['maximized'] == true,
  );
}

/// What to save in place of [before]. Without a place, as on Wayland, the one from
/// before stays. A size that makes no sense changes nothing.
Map<String, Object?> writePlacementRecord(
  SavedPlacement placement, {
  Map<String, Object?> before = const {},
}) {
  final width = _length(placement.size.width);
  final height = _length(placement.size.height);
  if (width == null || height == null) {
    return before;
  }
  final topLeft = placement.topLeft;
  return {
    ...before,
    'width': width,
    'height': height,
    if (topLeft != null && topLeft.isFinite) ...{
      'left': topLeft.dx,
      'top': topLeft.dy,
      'scale': placement.scale,
    },
    'maximized': placement.maximized,
  };
}

double? _number(Object? value) =>
    value is num && value.isFinite ? value.toDouble() : null;

double? _length(Object? value) => switch (_number(value)) {
  final length? when length > 0 => length,
  _ => null,
};

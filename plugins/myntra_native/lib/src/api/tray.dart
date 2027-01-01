import 'common.dart';

enum TrayRowKind { plain, tick, group, line }

final class TrayRow {
  final String id;
  final String label;
  final TrayRowKind kind;
  final String? shortcut;
  final bool enabled;
  final bool ticked;
  final Runs runs;
  final List<TrayRow> children;

  const TrayRow(
    this.id,
    this.label, {
    this.kind = TrayRowKind.plain,
    this.shortcut,
    this.enabled = true,
    this.ticked = false,
    this.runs = Runs.notifyOnly,
    this.children = const [],
  });
}

typedef TraySpeed = ({String up, String down});

/// [icon] is the full path of the picture at scale 1. The larger ones have the same
/// name, in the folders `2.0x`, `3.0x` and `4.0x` beside it.
final class TrayPicture {
  final String icon;
  final String label;
  final bool template;
  final TraySpeed? speed;
  final List<TrayRow> rows;

  const TrayPicture({
    required this.icon,
    required this.label,
    required this.rows,
    this.template = false,
    this.speed,
  });
}

enum TrayOutcome { shown, retrying }

enum TrayPlace { present, absent, unknown }

abstract interface class TrayControl {
  Future<TrayOutcome> present(TrayPicture picture);

  void setSpeed(TraySpeed? speed);

  /// Nothing can be presented afterwards. False when the system did not take the
  /// icon away in time.
  Future<bool> dismiss();

  TrayPlace get place;

  /// Every listener gets the current one first.
  Stream<TrayPlace> get places;

  Stream<void> get clicks;

  /// The [TrayRow.id] of what was chosen.
  Stream<String> get selections;
}

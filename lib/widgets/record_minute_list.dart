import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

String recordMinuteLabel(int minute, DateTime now) {
  final today = now.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  final local = DateTime.fromMicrosecondsSinceEpoch(
    minute * Duration.microsecondsPerMinute,
  );
  final time = '${two(local.hour)}:${two(local.minute)}';
  final isToday =
      local.year == today.year &&
      local.month == today.month &&
      local.day == today.day;
  return isToday ? time : '${two(local.month)}-${two(local.day)} $time';
}

sealed class MinuteRow<T> {
  const MinuteRow();
}

final class MinuteRecord<T> extends MinuteRow<T> {
  final T item;

  final ItemPosition position;

  const MinuteRecord(this.item, this.position);
}

final class MinuteHeader<T> extends MinuteRow<T> {
  final Object minute;
  final String label;
  final int count;

  const MinuteHeader(this.minute, this.label, this.count);

  ValueKey<(String, Object)> get key => ValueKey(('minute', minute));
}

/// A [RecordMinuteList]'s rows, oldest first, each minute's records ahead of
/// the header that closes them.
abstract interface class MinuteRows<T> {
  int get length;

  MinuteRow<T> rowAt(int index);

  Key keyOf(T item);

  /// Where the row built under [key] is now.
  int? indexOfKey(Key key);
}

/// Newest at the top, each row keyed to its record so one arriving above
/// them moves the rows built rather than building them anew.
class RecordMinuteList<T> extends StatelessWidget {
  final MinuteRows<T> rows;
  final ScrollController? controller;
  final ScrollPhysics? physics;
  final EdgeInsetsGeometry? padding;
  final Widget Function(T item) itemBuilder;
  final bool addAutomaticKeepAlives;

  const RecordMinuteList({
    super.key,
    required this.rows,
    required this.itemBuilder,
    this.controller,
    this.physics,
    this.padding,
    this.addAutomaticKeepAlives = true,
  });

  @override
  Widget build(BuildContext context) {
    return ArrivalCacheExtentBuilder(
      builder: (cacheExtent) => CustomScrollView(
        reverse: true,
        shrinkWrap: true,
        controller: controller,
        physics: physics,
        scrollCacheExtent: cacheExtent,
        slivers: [
          SliverPadding(
            padding: padding ?? EdgeInsets.zero,
            sliver: SliverPrismList(
              itemCount: rows.length,
              estimatedItemExtent: recordListEstimatedExtent,
              findChildIndexCallback: rows.indexOfKey,
              anchorAtEnd: true,
              addAutomaticKeepAlives: addAutomaticKeepAlives,
              itemBuilder: (context, index) => switch (rows.rowAt(index)) {
                MinuteHeader(:final key, :final label, :final count) =>
                  KeyedSubtree(
                    key: key,
                    child: RecordMinuteHeader(label: label, count: count),
                  ),
                MinuteRecord(:final item, :final position) => KeyedSubtree(
                  key: rows.keyOf(item),
                  child: ItemPositionProvider(
                    position: position,
                    child: itemBuilder(item),
                  ),
                ),
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// The minute a run of records opened in, and how many it holds.
class RecordMinuteHeader extends StatelessWidget {
  final String label;
  final int count;

  const RecordMinuteHeader({
    super.key,
    required this.label,
    required this.count,
  });

  @override
  Widget build(BuildContext context) {
    final color = context.colorScheme.onSurfaceVariant;
    TextStyle styleOf({required bool emphasized}) => AppTextStyle.footnote
        .of(context, emphasized: emphasized)
        .toTabular
        .copyWith(color: color);
    final leading = context.listInsets.leading;
    return Padding(
      padding: EdgeInsets.fromLTRB(leading, 14, leading, 6),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: label, style: styleOf(emphasized: true)),
            TextSpan(text: '  $count'),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: styleOf(emphasized: false),
      ),
    );
  }
}

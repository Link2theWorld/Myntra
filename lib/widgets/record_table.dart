import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';

class RecordHeaderCell extends StatelessWidget {
  final String label;
  final bool end;
  final TextStyle style;
  final double inset;

  /// Null unless the rows are sorted by this column.
  final bool? descending;
  final VoidCallback? onTap;

  const RecordHeaderCell({
    super.key,
    required this.label,
    required this.end,
    required this.style,
    required this.inset,
    required this.descending,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final descending = this.descending;
    final color = descending == null
        ? style.color
        : context.colorScheme.onSurface;
    final content = Padding(
      padding: EdgeInsets.symmetric(horizontal: inset),
      child: Row(
        mainAxisAlignment: end
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        spacing: 2,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: style.copyWith(color: color),
            ),
          ),
          if (descending != null)
            GlyphIcon(
              descending ? AppGlyphs.arrowDown : AppGlyphs.arrowUp,
              size: 12,
              color: color,
            ),
        ],
      ),
    );
    final onTap = this.onTap;
    if (onTap == null) {
      return content;
    }
    return PressSurface(
      fill: Colors.transparent,
      shape: AppShape.all(AppCorner.none),
      childFills: true,
      onPressed: onTap,
      child: SizedBox.expand(child: content),
    );
  }
}

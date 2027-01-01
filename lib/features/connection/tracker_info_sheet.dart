import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tracker_menu.dart';
import 'tracker_app_well.dart';
import 'tracker_clock.dart';
import 'tracker_texts.dart';
import 'tracker_info_detail.dart';

void showTrackerInfoDetail(
  BuildContext context,
  TrackerInfo trackerInfo,
  String title,
) {
  // A connection cleared from the log keeps the state it was last seen in.
  var current = trackerInfo;
  final actions = TrackerMenuScope.of(context);
  showNestedSheet<void>(
    context,
    builder: (_) => TrackerMenuScope(
      actions: actions ?? const TrackerMenuActions(),
      child: DetailSheet(
        title: title,
        menu: Builder(
          builder: (context) => DetailMenuButton(
            items: () => trackerDetailMenuItems(context, current),
          ),
        ),
        child: TrackerClock(
          child: Consumer(
            builder: (context, ref, _) {
              current =
                  ref.watch(
                    requestsProvider.select((log) => log[trackerInfo.id]),
                  ) ??
                  current;
              return TrackerInfoDetailView(
                trackerInfo: current,
                header: TrackerInfoHeader(trackerInfo: current),
              );
            },
          ),
        ),
      ),
    ),
  );
}

class TrackerInfoHeader extends ConsumerWidget {
  final TrackerInfo trackerInfo;

  const TrackerInfoHeader({super.key, required this.trackerInfo});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final close = TrackerMenuScope.of(context)?.close;
    return DetailHeader(
      well: (size) => TrackerAppWell(trackerInfo: trackerInfo, size: size),
      title: trackerInfo.title,
      subtitle: TrackerLifetime(
        trackerInfo: trackerInfo,
        builder: (lifetime) => RecordLabelLine(
          text: trackerInfo.metadata.process.trim(),
          labels: [
            for (final part in trackerHeadlineLabels(
              appLocalizations,
              trackerInfo,
              lifetime,
            ))
              RecordLabel(
                label: part.text.nodeFlags,
                tone: part.failed ? RecordTone.error : RecordTone.neutral,
              ),
          ],
        ),
      ),
      actions: [
        if (close != null && trackerInfo.isActive)
          AppBarActionButton(
            data: IconButtonData(
              glyph: AppGlyphs.block,
              tooltip: appLocalizations.closeConnection,
              onPressed: () => close(trackerInfo),
            ),
            icon: GlyphIcon(AppGlyphs.block, color: context.colorScheme.error),
          ),
      ],
    );
  }
}

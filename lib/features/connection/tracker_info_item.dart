import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import 'tracker_menu.dart';
import 'tracker_texts.dart';

List<PopupMenuItem> trackerInfoMenuItems(
  BuildContext context,
  TrackerInfo trackerInfo,
) {
  final appLocalizations = context.appLocalizations;
  final metadata = trackerInfo.metadata;
  final destination = trackerEndpointText(
    metadata.destinationIP,
    metadata.destinationPort,
  );
  final menuActions = TrackerMenuScope.of(context);
  final close = menuActions?.close;
  final onlyApp = menuActions?.onlyApp;
  final rule = trackerRuleMenuItem(context, trackerInfo);
  return [
    ?rule,
    if (close != null && trackerInfo.isActive)
      PopupMenuItem(
        glyph: AppGlyphs.block,
        label: appLocalizations.closeConnection,
        danger: true,
        section: rule == null ? null : const PopupMenuSection(),
        onPressed: () => close(trackerInfo),
      ),
    if (metadata.host.isNotEmpty)
      copyMenuItem(
        appLocalizations.copyHost,
        trackerCopyText(trackerInfo),
        section: const PopupMenuSection(),
      ),
    if (metadata.host.isEmpty && destination.isNotEmpty)
      copyMenuItem(
        appLocalizations.copyDestination,
        trackerCopyText(trackerInfo),
        section: const PopupMenuSection(),
      ),
    if (onlyApp != null && metadata.process.isNotEmpty)
      PopupMenuItem(
        glyph: AppGlyphs.filter,
        label: appLocalizations.onlyThisApp,
        section: const PopupMenuSection(),
        onPressed: () => onlyApp(trackerInfo),
      ),
  ];
}

class TrackerTraffic extends StatelessWidget {
  final TrackerInfo trackerInfo;

  const TrackerTraffic({super.key, required this.trackerInfo});

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final secondary = colorScheme.onSurfaceVariant;
    final total = (trackerInfo.upload + trackerInfo.download).traffic.show;
    final active = trackerInfo.isActive;
    return PlainTextLines(spacing: 2, [
      (
        text: active ? trackerSpeedText(trackerInfo) : total,
        style: AppTextStyle.footnote
            .of(context, emphasized: active)
            .toTabular
            .copyWith(color: active ? colorScheme.onSurface : secondary),
      ),
      if (active)
        (
          text: total,
          style: AppTextStyle.caption2
              .of(context)
              .toTabular
              .copyWith(color: secondary),
        ),
    ]);
  }
}

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/views/rules/target_sheet.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import 'tracker_texts.dart';

/// What a page lets a connection's menu do to its list.
class TrackerMenuActions {
  final ValueChanged<TrackerInfo>? close;
  final ValueChanged<TrackerInfo>? onlyApp;

  const TrackerMenuActions({this.close, this.onlyApp});
}

class TrackerMenuScope extends InheritedWidget {
  final TrackerMenuActions actions;

  const TrackerMenuScope({
    super.key,
    required this.actions,
    required super.child,
  });

  static TrackerMenuActions? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TrackerMenuScope>()?.actions;

  @override
  bool updateShouldNotify(TrackerMenuScope oldWidget) => false;
}

PopupMenuItem? trackerRuleMenuItem(
  BuildContext context,
  TrackerInfo trackerInfo,
) {
  final Metadata(:host, :destinationIP) = trackerInfo.metadata;
  return siteRuleMenuItem(context, host.isEmpty ? destinationIP : host);
}

/// What the ⋯ at the head of a connection's detail offers.
List<PopupMenuItem> trackerDetailMenuItems(
  BuildContext context,
  TrackerInfo trackerInfo,
) {
  final appLocalizations = context.appLocalizations;
  final metadata = trackerInfo.metadata;
  final destination = trackerEndpointText(
    metadata.destinationIP,
    metadata.destinationPort,
  );
  final rule = trackerRuleMenuItem(context, trackerInfo);
  final firstCopy = rule == null ? null : const PopupMenuSection();
  return [
    ?rule,
    if (metadata.host.isNotEmpty)
      copyMenuItem(
        appLocalizations.copyHost,
        metadata.host,
        section: firstCopy,
      ),
    if (destination.isNotEmpty)
      copyMenuItem(
        appLocalizations.copyDestination,
        destination,
        section: metadata.host.isEmpty ? firstCopy : null,
      ),
    copyMenuItem(
      appLocalizations.copySummary,
      trackerSummaryText(appLocalizations, trackerInfo),
    ),
  ];
}

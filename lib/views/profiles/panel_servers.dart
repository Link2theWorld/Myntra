import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/add_panel_server.dart';
import 'package:fl_clash/views/profiles/panel_server.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The Mintyx panels under the profiles, in the profiles' columns.
class PanelServersSliver extends ConsumerWidget {
  const PanelServersSliver({
    super.key,
    required this.columns,
    required this.spacing,
    required this.itemExtent,
  });

  final int columns;
  final double spacing;
  final double itemExtent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final servers = ref.watch(panelServersProvider);
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListHeader(
            title: appLocalizations.panelServers,
            actions: [
              IconButtonData(
                glyph: AppGlyphs.add,
                tooltip: appLocalizations.addPanelServer,
                onPressed: () => showAddPanelServerSheet(context),
              ),
            ],
          ),
        ),
        SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: spacing,
            crossAxisSpacing: spacing,
            mainAxisExtent: itemExtent,
          ),
          itemCount: servers.length,
          itemBuilder: (_, index) {
            final server = servers[index];
            return PanelServerItem(
              key: ValueKey(server.id),
              server: server,
              minHeight: itemExtent,
            );
          },
        ),
      ],
    );
  }
}

class PanelServerItem extends ConsumerWidget {
  const PanelServerItem({
    super.key,
    required this.server,
    required this.minHeight,
  });

  final PanelServer server;
  final double minHeight;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final overview = ref.watch(panelOverviewProvider(server.id));
    final value = overview.value;
    final error = overview.isLoading ? null : overview.error;
    final caption = AppTextStyle.footnote.of(context).toLighter;
    final danger = TextStyle(color: context.colorScheme.error);
    return ContextMenuRegion(
      menuItems: panelServerMenuItems(context, ref, server),
      child: Card(
        radius: AppCorner.xl,
        onPressed: () => openPanelServer(context, server),
        child: ListItem(
          minTileHeight: minHeight,
          title: Text(
            server.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.headline.of(context),
          ),
          subtitle: Text.rich(
            switch ((error, value)) {
              (final error?, _) => TextSpan(
                text: _errorText(appLocalizations, error),
                style: danger,
              ),
              (_, final value?) => _summary(appLocalizations, value, danger),
              _ => TextSpan(text: server.host),
            },
            style: caption,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: overview.isLoading
              ? const ActivityIndicator(size: 24)
              : const DisclosureIndicator(),
        ),
      ),
    );
  }

  TextSpan _summary(
    AppLocalizations appLocalizations,
    PanelOverview value,
    TextStyle danger,
  ) {
    final (:status, :engine) = value;
    return TextSpan(
      children: [
        if (engine.running)
          TextSpan(text: appLocalizations.xrayRunning)
        else
          TextSpan(text: appLocalizations.xrayStopped, style: danger),
        TextSpan(
          text: [
            '',
            appLocalizations.panelLinesCount(status.lineCount),
            appLocalizations.panelVisitorsCount(status.clientCount),
            status.total.traffic.show,
          ].join(' · '),
        ),
      ],
    );
  }

  String _errorText(AppLocalizations appLocalizations, Object error) =>
      '${appLocalizations.panelUnreachable} · '
      '${userFacingErrorMessage(error, appLocalizations)}';
}

void openPanelServer(BuildContext context, PanelServer server) {
  unawaited(BaseNavigator.push(context, PanelServerView(serverId: server.id)));
}

List<PopupMenuItem> panelServerMenuItems(
  BuildContext context,
  WidgetRef ref,
  PanelServer server,
) {
  final appLocalizations = context.appLocalizations;
  return [
    PopupMenuItem(
      glyph: AppGlyphs.openExternal,
      label: appLocalizations.openInBrowser,
      onPressed: () => openPanelInBrowser(ref, server),
    ),
    PopupMenuItem(
      danger: true,
      glyph: AppGlyphs.delete,
      label: appLocalizations.remove,
      onPressed: () => removePanelServer(ref, server),
    ),
  ];
}

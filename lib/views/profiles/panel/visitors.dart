import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Future<void> openPanelVisitorEditor(
  BuildContext context,
  PanelServer server, {
  PanelVisitor? visitor,
}) async {}

class PanelVisitorItem extends ConsumerWidget {
  const PanelVisitorItem({
    super.key,
    required this.server,
    required this.visitor,
  });

  final PanelServer server;
  final PanelVisitor visitor;

  String _subtitle(AppLocalizations appLocalizations) {
    final used = visitor.used.traffic.show;
    return [
      if (visitor.quotaBytes > 0)
        appLocalizations.panelUsage(used, visitor.quotaBytes.traffic.show)
      else
        used,
      switch (visitor.disabled) {
        '' => null,
        'quota' => appLocalizations.visitorQuotaReached,
        'expired' => appLocalizations.visitorExpired,
        _ => appLocalizations.disabled,
      },
    ].nonNulls.join(' · ');
  }

  void _toggle(WidgetRef ref, bool enabled) {
    unawaited(
      globalState.safeRun(
        () => ref
            .read(panelActionsProvider.notifier)
            .setVisitorEnabled(server.id, visitor.id, enabled),
      ),
    );
  }

  Future<void> _import(WidgetRef ref) async {
    final appLocalizations = currentAppLocalizations;
    final confirmed = await dialogs.showMessage(
      title: appLocalizations.importAsProfile,
      message: TextSpan(text: appLocalizations.importVisitorTip(visitor.name)),
      confirmText: appLocalizations.import,
    );
    if (confirmed != true) {
      return;
    }
    final added = await globalState.safeRun(
      () => ref
          .read(panelActionsProvider.notifier)
          .importVisitor(server, visitor),
    );
    if (added == false) {
      dialogs.showBanner(appLocalizations.profileAlreadyAdded);
    }
  }

  Future<void> _refreshSubscription(WidgetRef ref) async {
    final appLocalizations = currentAppLocalizations;
    final confirmed = await dialogs.showMessage(
      title: appLocalizations.refreshSubscription,
      message: TextSpan(text: appLocalizations.refreshVisitorTip(visitor.name)),
      confirmText: appLocalizations.refresh,
    );
    if (confirmed != true) {
      return;
    }
    final ok = await globalState.safeRun(() async {
      await ref
          .read(panelActionsProvider.notifier)
          .refreshVisitorSubscription(server, visitor);
      return true;
    });
    if (ok == true) {
      dialogs.showBanner(
        appLocalizations.subscriptionRefreshed,
        level: BannerLevel.success,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final localProfileId = server.isSsh
        ? server.visitorProfiles[visitor.id]
        : null;
    final hasLocalProfile =
        localProfileId != null &&
        ref.watch(
          profilesProvider.select(
            (profiles) => profiles.getProfile(localProfileId) != null,
          ),
        );
    return ContextMenuRegion(
      menuItems: [
        if (hasLocalProfile)
          PopupMenuItem(
            glyph: AppGlyphs.sync,
            label: appLocalizations.refreshSubscription,
            onPressed: () => _refreshSubscription(ref),
          )
        else
          PopupMenuItem(
            glyph: AppGlyphs.cloudDownload,
            label: appLocalizations.importAsProfile,
            onPressed: () => _import(ref),
          ),
      ],
      child: DecorationListItem(
        title: Text(visitor.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(_subtitle(appLocalizations)),
        trailing: Switch(
          value: visitor.isEnabled,
          semanticLabel: visitor.name,
          onChanged: visitor.canToggle
              ? (enabled) => _toggle(ref, enabled)
              : null,
        ),
        onPressed: hasLocalProfile
            ? () => _refreshSubscription(ref)
            : () => _import(ref),
      ),
    );
  }
}

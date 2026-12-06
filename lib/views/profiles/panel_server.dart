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
import 'package:url_launcher/url_launcher.dart';

void openPanelInBrowser(WidgetRef ref, PanelServer server) {
  if (!server.isSsh) {
    unawaited(launchUrl(Uri.parse(server.url)));
    return;
  }
  unawaited(
    globalState.safeRun(() async {
      final uri = await ref
          .read(panelActionsProvider.notifier)
          .openInBrowser(server);
      await launchUrl(uri);
    }),
  );
}

/// True once the server and its token are gone.
Future<bool> removePanelServer(WidgetRef ref, PanelServer server) async {
  final appLocalizations = currentAppLocalizations;
  final confirmed = await dialogs.showMessage(
    message: TextSpan(text: appLocalizations.removePanelServerTip(server.name)),
    confirmText: appLocalizations.remove,
    destructive: true,
  );
  if (confirmed != true) {
    return false;
  }
  final removed = await globalState.safeRun(() async {
    await ref.read(panelActionsProvider.notifier).remove(server);
    return true;
  });
  return removed ?? false;
}

class PanelServerView extends ConsumerWidget {
  const PanelServerView({super.key, required this.serverId});

  final String serverId;

  void _refresh(WidgetRef ref) {
    ref
      ..invalidate(panelApiProvider(serverId))
      ..invalidate(panelOverviewProvider(serverId))
      ..invalidate(panelLinesProvider(serverId))
      ..invalidate(panelVisitorsProvider(serverId));
  }

  Future<void> _restartXray(WidgetRef ref) async {
    final appLocalizations = currentAppLocalizations;
    final confirmed = await dialogs.showMessage(
      title: appLocalizations.restartXray,
      message: TextSpan(text: appLocalizations.restartXrayTip),
      confirmText: appLocalizations.restart,
    );
    if (confirmed != true) {
      return;
    }
    await globalState.safeRun(
      () => ref.read(panelActionsProvider.notifier).restartEngine(serverId),
    );
  }

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    PanelServer server,
  ) async {
    final navigator = Navigator.of(context);
    if (await removePanelServer(ref, server)) {
      navigator.maybePop();
    }
  }

  Future<void> _refreshLocalSubscriptions(
    WidgetRef ref,
    PanelServer server,
  ) async {
    final refreshed = await globalState.safeRun(
      () => ref
          .read(panelActionsProvider.notifier)
          .refreshLocalSubscriptions(server),
    );
    if (refreshed != null && refreshed > 0) {
      dialogs.showBanner(
        currentAppLocalizations.subscriptionRefreshed,
        level: BannerLevel.success,
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final server = ref.watch(panelServerProvider(serverId));
    final overview = ref.watch(panelOverviewProvider(serverId));
    final hasLocalSubscriptions =
        server != null &&
        server.isSsh &&
        server.visitorProfiles.isNotEmpty &&
        ref.watch(
          profilesProvider.select(
            (profiles) => server.visitorProfiles.values.any(
              (profileId) => profiles.getProfile(profileId) != null,
            ),
          ),
        );
    final scaffold = Scaffold(
      backgroundColor: SkyColors.of(context).clear,
      title: server?.name ?? '',
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.refresh,
          tooltip: appLocalizations.refresh,
          isLoading: overview.isLoading,
          onPressed: () => _refresh(ref),
        ),
      ],
      menuItems: server == null
          ? const []
          : [
              PopupMenuItem(
                glyph: AppGlyphs.openExternal,
                label: appLocalizations.openInBrowser,
                onPressed: () => openPanelInBrowser(ref, server),
              ),
              if (hasLocalSubscriptions)
                PopupMenuItem(
                  glyph: AppGlyphs.sync,
                  label: appLocalizations.refreshSubscriptions,
                  onPressed: () => _refreshLocalSubscriptions(ref, server),
                ),
              PopupMenuItem(
                glyph: AppGlyphs.reset,
                label: appLocalizations.restartXray,
                onPressed: () => _restartXray(ref),
              ),
              PopupMenuItem(
                danger: true,
                glyph: AppGlyphs.delete,
                label: appLocalizations.remove,
                onPressed: () => _remove(context, ref, server),
              ),
            ],
      body: server == null
          ? const SizedBox.shrink()
          : NullStatusSwitcher(
              isLoading: overview.isLoading && !overview.hasValue,
              isEmpty: overview.hasError && !overview.isLoading,
              nullStatus: NullStatus(
                illustration: NullStatusIllustration.error,
                label: appLocalizations.panelUnreachable,
                description: overview.hasError
                    ? userFacingErrorMessage(overview.error!, appLocalizations)
                    : null,
                action: TonalButton(
                  size: TonalButtonSize.bar,
                  glyph: AppGlyphs.refresh,
                  label: appLocalizations.retry,
                  onPressed: () => _refresh(ref),
                ),
              ),
              child: _PanelServerBody(server: server, overview: overview.value),
            ),
    );
    return Stack(
      children: [
        const Positioned.fill(child: SkyBackdrop()),
        scaffold,
      ],
    );
  }
}

class _PanelServerBody extends ConsumerWidget {
  const _PanelServerBody({required this.server, required this.overview});

  final PanelServer server;
  final PanelOverview? overview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final lines = ref.watch(panelLinesProvider(server.id));
    final visitors = ref.watch(panelVisitorsProvider(server.id));
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: context.listInsets.page().copyWith(
            top: context.sectionsTopPadding,
            bottom: 16 + context.bottomInset,
          ),
          sliver: SliverMainAxisGroup(
            slivers: [
              if (overview case final overview?)
                SliverToBoxAdapter(
                  child: _Overview(server: server, overview: overview),
                ),
              ..._section(
                context,
                title: appLocalizations.panelLines,
                value: lines,
                itemBuilder: (line) => _LineItem(
                  key: ValueKey(line.id),
                  server: server,
                  line: line,
                ),
              ),
              ..._section(
                context,
                title: appLocalizations.panelVisitors,
                value: visitors,
                itemBuilder: (visitor) => _VisitorItem(
                  key: ValueKey(visitor.id),
                  server: server,
                  visitor: visitor,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _section<T>(
    BuildContext context, {
    required String title,
    required AsyncValue<List<T>> value,
    required Widget Function(T item) itemBuilder,
  }) {
    final appLocalizations = context.appLocalizations;
    final items = value.value;
    final note = switch ((items, value.error)) {
      (null, final error?) => userFacingErrorMessage(error, appLocalizations),
      (null, _) => '',
      ([], _) => appLocalizations.noData,
      _ => null,
    };
    if (note != null) {
      return [
        SliverToBoxAdapter(
          child: generateSection(
            title: title,
            items: [
              DecorationListItem(
                title: note.isEmpty
                    ? const Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: ActivityIndicator(size: 20),
                      )
                    : Text(note, style: AppTextStyle.body.of(context).toLight),
              ),
            ],
          ),
        ),
      ];
    }
    return [
      generateSliverSection(
        title: title,
        items: items!,
        itemBuilder: itemBuilder,
      ),
    ];
  }
}

class _Overview extends StatelessWidget {
  const _Overview({required this.server, required this.overview});

  final PanelServer server;
  final PanelOverview overview;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final (:status, :engine) = overview;
    final secondary = AppTextStyle.body.of(context).toLight;
    final error = TextStyle(color: context.colorScheme.error);
    Widget value(String text, {TextStyle? style}) =>
        Text(text, style: secondary.merge(style));
    return generateSection(
      atTop: true,
      footer: server.isPlainHttp
          ? appLocalizations.panelPlainHttpWarning
          : null,
      items: [
        DecorationListItem(
          title: const Text('Xray'),
          trailing: value(
            [
              if (engine.running)
                appLocalizations.xrayRunning
              else
                appLocalizations.xrayStopped,
              if (engine.version.isNotEmpty) engine.version,
            ].join(' · '),
            style: engine.running ? null : error,
          ),
        ),
        DecorationListItem(
          title: Text(appLocalizations.panelLines),
          trailing: value('${status.lineCount}'),
        ),
        DecorationListItem(
          title: Text(appLocalizations.panelVisitors),
          trailing: value(
            '${status.activeClientCount} / ${status.clientCount}',
          ),
        ),
        DecorationListItem(
          title: Text(appLocalizations.totalTraffic),
          trailing: value(
            '↑ ${status.totalUp.traffic.show}  ↓ ${status.totalDown.traffic.show}',
          ),
        ),
      ],
    );
  }
}

class _LineItem extends ConsumerWidget {
  const _LineItem({super.key, required this.server, required this.line});

  final PanelServer server;
  final PanelLine line;

  void _toggle(WidgetRef ref, bool enabled) {
    unawaited(
      globalState.safeRun(
        () => ref
            .read(panelActionsProvider.notifier)
            .setLineEnabled(server.id, line.id, enabled),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DecorationListItem(
      leading: GlyphIcon(ProtocolGlyphs.of(line.protocol)),
      title: Text(line.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${line.protocol} · ${line.port}'),
      trailing: Switch(
        value: line.enabled,
        semanticLabel: line.name,
        onChanged: (enabled) => _toggle(ref, enabled),
      ),
    );
  }
}

class _VisitorItem extends ConsumerWidget {
  const _VisitorItem({super.key, required this.server, required this.visitor});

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

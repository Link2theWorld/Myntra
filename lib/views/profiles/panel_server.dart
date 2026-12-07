import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/providers/panel_admin.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/panel/account.dart';
import 'package:fl_clash/views/profiles/panel/apps.dart';
import 'package:fl_clash/views/profiles/panel/attacks.dart';
import 'package:fl_clash/views/profiles/panel/audit.dart';
import 'package:fl_clash/views/profiles/panel/common.dart';
import 'package:fl_clash/views/profiles/panel/exits.dart';
import 'package:fl_clash/views/profiles/panel/lines.dart';
import 'package:fl_clash/views/profiles/panel/logs.dart';
import 'package:fl_clash/views/profiles/panel/reach.dart';
import 'package:fl_clash/views/profiles/panel/rules.dart';
import 'package:fl_clash/views/profiles/panel/settings.dart';
import 'package:fl_clash/views/profiles/panel/visitors.dart';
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
      ..invalidate(panelLineListProvider(serverId))
      ..invalidate(panelVisitorsProvider(serverId))
      ..invalidate(panelSshPasswordLoginProvider(serverId));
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
    return PanelBackdrop(child: scaffold);
  }
}

const _sshKeyGuideUrl = 'https://fand.dev/go/mintyx-ssh-key';

String? _firewallReminder(
  AppLocalizations appLocalizations,
  List<PanelLine> lines,
) {
  final blocked = lines
      .where(
        (line) =>
            line.enabled &&
            (line.firewall == 'closed' || line.firewall == 'unknown'),
      )
      .toList();
  if (blocked.isEmpty) {
    return null;
  }
  final rules = blocked
      .map((line) => '${line.port}/${line.network}')
      .join(appLocalizations.panelRuleListSeparator);
  return blocked.any((line) => line.firewall == 'unknown')
      ? appLocalizations.panelLinesFirewallUnknown(rules)
      : appLocalizations.panelLinesFirewallClosed(rules);
}

class _PanelServerBody extends ConsumerStatefulWidget {
  const _PanelServerBody({required this.server, required this.overview});

  final PanelServer server;
  final PanelOverview? overview;

  @override
  ConsumerState<_PanelServerBody> createState() => _PanelServerBodyState();
}

class _PanelServerBodyState extends ConsumerState<_PanelServerBody>
    with WidgetsBindingObserver, ActivePollingMixin<_PanelServerBody> {
  @override
  Duration get pollInterval => const Duration(seconds: 30);

  @override
  bool get pollOnStart => false;

  @override
  Future<void> poll(PollGuard isCurrent) {
    final provider = panelVisitorsProvider(widget.server.id);
    final visitors = ref.read(provider);
    if (!visitors.hasValue || visitors.isLoading) {
      return Future.value();
    }
    return ref.refresh(provider.future);
  }

  @override
  Widget build(BuildContext context) {
    final server = widget.server;
    final overview = widget.overview;
    final appLocalizations = context.appLocalizations;
    final lines = ref.watch(panelLinesProvider(server.id));
    final visitors = ref.watch(panelVisitorsProvider(server.id));
    final sshPasswordLogin = ref
        .watch(panelSshPasswordLoginProvider(server.id))
        .value;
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
                  child: _Overview(
                    server: server,
                    overview: overview,
                    lines: lines.value,
                    visitors: visitors.value,
                  ),
                ),
              if (sshPasswordLogin == 'on')
                const SliverToBoxAdapter(child: _SshPasswordWarning()),
              ..._section(
                context,
                title: appLocalizations.panelLines,
                value: lines,
                empty: appLocalizations.panelLinesEmpty,
                footer: switch (lines.value) {
                  final lines? => _firewallReminder(appLocalizations, lines),
                  null => null,
                },
                actions: [
                  IconButtonData(
                    glyph: AppGlyphs.add,
                    tooltip: appLocalizations.panelAddLine,
                    onPressed: () => openPanelLineEditor(context, server),
                  ),
                ],
                itemBuilder: (line) => PanelLineItem(
                  key: ValueKey(line.id),
                  server: server,
                  line: line,
                ),
              ),
              ..._section(
                context,
                title: appLocalizations.panelVisitors,
                value: visitors,
                empty: appLocalizations.panelVisitorsEmpty,
                actions: [
                  IconButtonData(
                    glyph: AppGlyphs.add,
                    tooltip: appLocalizations.panelAddVisitor,
                    onPressed: () => openPanelVisitorEditor(context, server),
                  ),
                ],
                itemBuilder: (visitor) => PanelVisitorItem(
                  key: ValueKey(visitor.id),
                  server: server,
                  visitor: visitor,
                ),
              ),
              SliverToBoxAdapter(child: _Manage(server: server)),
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
    required String empty,
    required List<IconButtonData> actions,
    required Widget Function(T item) itemBuilder,
    String? footer,
  }) {
    final items = value.value;
    if (items == null) {
      return [
        SliverToBoxAdapter(
          child: generateSection(
            title: title,
            actions: actions,
            items: [panelSectionNote(context, error: value.error)],
          ),
        ),
      ];
    }
    if (items.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: generateSection(
            title: title,
            actions: actions,
            items: [
              DecorationListItem(
                title: Text(
                  empty,
                  style: AppTextStyle.body.of(context).toLight,
                ),
              ),
            ],
          ),
        ),
      ];
    }
    return [
      generateSliverSection(
        title: title,
        actions: actions,
        footer: footer,
        items: items,
        itemBuilder: itemBuilder,
      ),
    ];
  }
}

class _Overview extends StatelessWidget {
  const _Overview({
    required this.server,
    required this.overview,
    required this.lines,
    required this.visitors,
  });

  final PanelServer server;
  final PanelOverview overview;
  final List<PanelLine>? lines;

  /// Fresher than the status, whose counts and traffic sum these visitors.
  final List<PanelVisitor>? visitors;

  String _xray(AppLocalizations appLocalizations, PanelEngine engine) {
    if (!engine.binaryFound && !engine.running) {
      return appLocalizations.xrayNotFound;
    }
    return [
      if (engine.running)
        appLocalizations.xrayRunning
      else
        appLocalizations.xrayStopped,
      if (engine.version.isNotEmpty) engine.version,
    ].join(' · ');
  }

  String _caddy(AppLocalizations appLocalizations, PanelProcess caddy) {
    if (!caddy.binaryFound) {
      return appLocalizations.panelCaddyMissing;
    }
    return [
      if (caddy.running)
        appLocalizations.running
      else
        appLocalizations.panelCaddyIdle,
      if (caddy.version.isNotEmpty) caddy.version,
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final (:status, :engine) = overview;
    final secondary = AppTextStyle.body.of(context).toLight;
    final error = TextStyle(color: context.colorScheme.error);
    Widget value(String text, {TextStyle? style}) =>
        Text(text, style: secondary.merge(style));
    final (totalUp, totalDown) = switch (visitors) {
      final visitors? => (
        visitors.fold(0, (sum, visitor) => sum + visitor.usedUp),
        visitors.fold(0, (sum, visitor) => sum + visitor.usedDown),
      ),
      null => (status.totalUp, status.totalDown),
    };
    final startedAt = status.panelStartedAt;
    final footer = [
      if (startedAt != null)
        appLocalizations.panelStartedAt(startedAt.toLocal().showFull),
      if (server.isPlainHttp) appLocalizations.panelPlainHttpWarning,
    ].join('\n');
    return generateSection(
      atTop: true,
      footer: footer.isEmpty ? null : footer,
      items: [
        DecorationListItem(
          title: const Text('Xray'),
          trailing: value(
            _xray(appLocalizations, engine),
            style: engine.running ? null : error,
          ),
        ),
        if (engine.naive case final caddy?)
          DecorationListItem(
            title: const Text('Caddy'),
            trailing: value(
              _caddy(appLocalizations, caddy),
              style: caddy.binaryFound ? null : error,
            ),
          ),
        DecorationListItem(
          title: Text(appLocalizations.panelLines),
          trailing: value(switch (lines) {
            final lines? => appLocalizations.panelLinesSummary(
              lines.length,
              lines.where((line) => line.enabled).length,
              lines.where((line) => line.exitId != null).length,
            ),
            null => '${status.lineCount}',
          }),
        ),
        DecorationListItem(
          title: Text(appLocalizations.panelVisitors),
          trailing: value(switch (visitors) {
            final visitors? =>
              '${visitors.where((visitor) => visitor.isEnabled).length} / '
                  '${visitors.length}',
            null => '${status.activeClientCount} / ${status.clientCount}',
          }),
        ),
        DecorationListItem(
          title: Text(appLocalizations.totalTraffic),
          trailing: value(
            '↑ ${totalUp.traffic.show}  ↓ ${totalDown.traffic.show}',
          ),
        ),
      ],
    );
  }
}

class _SshPasswordWarning extends StatelessWidget {
  const _SshPasswordWarning();

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return generateSection(
      items: [
        DecorationListItem(
          leading: GlyphIcon(
            AppGlyphs.warning,
            color: context.colorScheme.warning,
          ),
          title: Text(appLocalizations.panelSshPasswordWarning),
          subtitle: Text(
            appLocalizations.panelSshKeyGuide,
            style: TextStyle(color: context.colorScheme.primary),
          ),
          trailing: const GlyphIcon(AppGlyphs.openExternal),
          onPressed: () => unawaited(launchUrl(Uri.parse(_sshKeyGuideUrl))),
        ),
      ],
    );
  }
}

class _Manage extends StatelessWidget {
  const _Manage({required this.server});

  final PanelServer server;

  Widget _row(
    BuildContext context, {
    required Glyph glyph,
    required String title,
    required Widget Function(String serverId) page,
  }) {
    return DecorationListItem(
      leading: GlyphIcon(glyph),
      title: Text(title),
      trailing: const DisclosureIndicator(),
      onPressed: () => unawaited(BaseNavigator.push(context, page(server.id))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return generateSection(
      title: appLocalizations.panelManage,
      items: [
        _row(
          context,
          glyph: AppGlyphs.split,
          title: appLocalizations.panelExitsAndRouting,
          page: (id) => PanelExitsView(serverId: id),
        ),
        _row(
          context,
          glyph: AppGlyphs.rules,
          title: appLocalizations.panelRules,
          page: (id) => PanelRulesView(serverId: id),
        ),
        _row(
          context,
          glyph: AppGlyphs.radar,
          title: appLocalizations.panelReach,
          page: (id) => PanelReachView(serverId: id),
        ),
        _row(
          context,
          glyph: AppGlyphs.block,
          title: appLocalizations.panelAttacks,
          page: (id) => PanelAttacksView(serverId: id),
        ),
        _row(
          context,
          glyph: AppGlyphs.appsList,
          title: appLocalizations.panelApps,
          page: (id) => PanelAppsView(serverId: id),
        ),
        _row(
          context,
          glyph: AppGlyphs.clock,
          title: appLocalizations.panelAudit,
          page: (id) => PanelAuditView(serverId: id),
        ),
        _row(
          context,
          glyph: AppGlyphs.logs,
          title: appLocalizations.panelEngineLogs,
          page: (id) => PanelEngineLogsView(serverId: id),
        ),
        _row(
          context,
          glyph: AppGlyphs.settings,
          title: appLocalizations.panelSettingsTitle,
          page: (id) => PanelSettingsView(serverId: id),
        ),
        _row(
          context,
          glyph: AppGlyphs.account,
          title: appLocalizations.panelAccount,
          page: (id) => PanelAccountView(serverId: id),
        ),
      ],
    );
  }
}

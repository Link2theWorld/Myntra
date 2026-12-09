import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/panel_pairing_issue.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/providers/panel_admin.dart';
import 'package:fl_clash/providers/panel_overview.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/panel/common.dart';
import 'package:fl_clash/views/profiles/panel/destinations.dart';
import 'package:fl_clash/views/profiles/panel/desktop_tabs.dart';
import 'package:fl_clash/views/profiles/panel/lines.dart';
import 'package:fl_clash/views/profiles/panel/visitors.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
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

/// A server's panel as a desktop: four sections under a floating dock, each
/// built on its first visit and kept, still, while another shows.
class PanelServerView extends ConsumerStatefulWidget {
  const PanelServerView({super.key, required this.serverId});

  final String serverId;

  @override
  ConsumerState<PanelServerView> createState() => _PanelServerViewState();
}

class _PanelServerViewState extends ConsumerState<PanelServerView>
    with SingleTickerProviderStateMixin {
  static const _tabFade = Duration(milliseconds: 150);
  static const _tabKeys = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
  ];

  late var _serverId = widget.serverId;
  var _tab = PanelDesktopTab.overview;
  var _visited = {PanelDesktopTab.overview};
  String? _refreshingId;

  /// Whether the server had answered by the time it came on screen; if not,
  /// the overview first shows an answer just given.
  bool? _arrivedAnswered;

  /// The dock stays over a switch to a server still on its way.
  var _docked = false;
  late final _fade = AnimationController(vsync: this, value: 1);
  late final _fadeIn = _fade.drive(CurveTween(curve: fadeTabCurve));

  bool get _refreshing => _refreshingId == _serverId;

  @override
  void initState() {
    super.initState();
    if (system.isDesktop) {
      HardwareKeyboard.instance.addHandler(_handleShortcut);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleShortcut);
    _fade.dispose();
    super.dispose();
  }

  void _fadeInContent() {
    final duration = context.motionDuration(_tabFade);
    if (duration == Duration.zero) {
      _fade.value = 1;
      return;
    }
    _fade
      ..duration = duration
      ..forward(from: 0);
  }

  void _selectTab(PanelDesktopTab tab) {
    if (tab == _tab) {
      return;
    }
    setState(() {
      _tab = tab;
      _visited = {..._visited, tab};
    });
    _fadeInContent();
  }

  void _openManagePage(PanelManagePage page) {
    unawaited(BaseNavigator.push(context, page.page(_serverId)));
  }

  /// Keeps the route and the section, and builds only that section anew.
  void _switchServer(String serverId) {
    if (serverId == _serverId) {
      return;
    }
    setState(() {
      _serverId = serverId;
      _visited = {_tab};
      _arrivedAnswered = null;
    });
    _fadeInContent();
  }

  Future<void> _refresh() async {
    final serverId = _serverId;
    ref
      ..invalidate(panelApiProvider(serverId))
      ..invalidate(panelOverviewProvider(serverId))
      ..invalidate(panelLineListProvider(serverId))
      ..invalidate(panelVisitorsProvider(serverId))
      ..invalidate(panelSshPasswordLoginProvider(serverId))
      ..invalidate(panelHostHealthProvider(serverId));
    setState(() => _refreshingId = serverId);
    await ref
        .read(panelOverviewProvider(serverId).future)
        .then<void>((_) {}, onError: (Object _) {});
    if (mounted && _refreshingId == serverId) {
      setState(() => _refreshingId = null);
    }
  }

  Future<void> _restartXray() async {
    final serverId = _serverId;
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

  Future<void> _remove(PanelServer server) async {
    final navigator = Navigator.of(context);
    if (await removePanelServer(ref, server)) {
      navigator.maybePop();
    }
  }

  Future<void> _refreshLocalSubscriptions(PanelServer server) async {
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

  // Kept-alive pages and pages under another route stay mounted too.
  bool get _isFrontmost {
    if (!mounted ||
        context.getInheritedWidgetOfExactType<PageActivityScope>()?.isActive ==
            false) {
      return false;
    }
    BuildContext? current = context;
    while (current != null && current.mounted) {
      final route = ModalRoute.of(current);
      if (route == null) {
        return true;
      }
      if (!route.isCurrent) {
        return false;
      }
      current = route.navigator?.context;
    }
    return true;
  }

  bool _handleShortcut(KeyEvent event) {
    if (event is! KeyDownEvent || !_isFrontmost) {
      return false;
    }
    bool pressed(LogicalKeyboardKey key) =>
        controlSingleActivator(key).accepts(event, HardwareKeyboard.instance);
    final server = ref.read(panelServerProvider(_serverId));
    if (server == null) {
      return false;
    }
    if (pressed(LogicalKeyboardKey.keyR)) {
      if (!_refreshing &&
          !_firstLoad(ref.read(panelOverviewProvider(_serverId)))) {
        unawaited(_refresh());
      }
      return true;
    }
    if (!_docked) {
      return false;
    }
    for (final (index, key) in _tabKeys.indexed) {
      if (pressed(key)) {
        _selectTab(PanelDesktopTab.values[index]);
        return true;
      }
    }
    if (!pressed(LogicalKeyboardKey.keyN)) {
      return false;
    }
    switch (_tab) {
      case PanelDesktopTab.lines:
        unawaited(openPanelLineEditor(context, server));
        return true;
      case PanelDesktopTab.visitors:
        unawaited(openPanelVisitorEditor(context, server));
        return true;
      case PanelDesktopTab.overview || PanelDesktopTab.manage:
        return false;
    }
  }

  NullStatus _neverAnswered(
    AppLocalizations appLocalizations,
    PanelServer server,
    Object? error,
  ) {
    final retry = TonalButton(
      size: TonalButtonSize.bar,
      glyph: AppGlyphs.refresh,
      label: appLocalizations.retry,
      onPressed: _refreshing ? null : _refresh,
    );
    if (error == null || panelPairingIssueOf(error) == null) {
      return NullStatus(
        illustration: NullStatusIllustration.error,
        label: appLocalizations.panelUnreachable,
        description: error == null
            ? null
            : userFacingErrorMessage(error, appLocalizations),
        action: retry,
      );
    }
    final (:text, :command) = panelRepairHint(appLocalizations, server);
    return NullStatus(
      illustration: NullStatusIllustration.error,
      label: appLocalizations.panelNeedsPairing,
      description: [?_pairingCause(appLocalizations, error), text].join('\n'),
      action: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 16,
        children: [
          if (command != null)
            SelectableText(command, textAlign: TextAlign.center),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (command != null)
                TonalButton(
                  size: TonalButtonSize.bar,
                  glyph: AppGlyphs.copy,
                  label: appLocalizations.copy,
                  onPressed: () => dialogs.copy(command),
                ),
              retry,
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTab(PanelDesktopTab tab, PanelServer server) => switch (tab) {
    PanelDesktopTab.overview => _PanelOverview(
      serverId: server.id,
      fresh: _arrivedAnswered == false,
      onOpenTab: _selectTab,
    ),
    PanelDesktopTab.lines => PanelLinesTab(server: server),
    PanelDesktopTab.visitors => PanelVisitorsTab(server: server),
    PanelDesktopTab.manage => PanelManageGrid(
      server: server,
      onOpen: _openManagePage,
    ),
  };

  Widget _buildTabs(PanelServer server) {
    final pageActive = PageActivityScope.isActiveOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        for (final tab in PanelDesktopTab.values)
          if (_visited.contains(tab))
            _TabSlot(
              key: ValueKey(tab),
              active: tab == _tab,
              pageActive: pageActive,
              opacity: tab == _tab ? _fadeIn : kAlwaysCompleteAnimation,
              child: _buildTab(tab, server),
            ),
      ],
    );
  }

  Widget _buildDock(AppLocalizations appLocalizations) {
    return NavigationDock(
      destinations: [
        for (final tab in PanelDesktopTab.values)
          NavigationDockDestination(
            glyph: tab.glyph,
            label: tab.label(appLocalizations),
          ),
      ],
      selectedIndex: _tab.index,
      onSelected: (index) => _selectTab(PanelDesktopTab.values[index]),
    );
  }

  Widget _buildDesktop(
    AppLocalizations appLocalizations,
    PanelServer server,
    AsyncValue<PanelOverview> overview,
  ) {
    final answered = overview.hasValue;
    final firstLoad = _firstLoad(overview);
    _arrivedAnswered ??= answered;
    _docked = answered || (_docked && firstLoad);
    return _DockFrame(
      docked: _docked,
      dock: _buildDock(appLocalizations),
      child: KeyedSubtree(
        key: ValueKey(server.id),
        child: _UnansweredPolling(
          serverId: server.id,
          answered: answered,
          child: NullStatusSwitcher(
            isLoading: firstLoad,
            isEmpty: overview.hasError && !answered,
            nullStatus: _neverAnswered(
              appLocalizations,
              server,
              overview.error,
            ),
            child: _buildTabs(server),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final serverId = _serverId;
    final server = ref.watch(panelServerProvider(serverId));
    final servers = ref.watch(panelServersProvider);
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
    final firstLoad = _firstLoad(overview);
    final scaffold = Scaffold(
      backgroundColor: SkyColors.of(context).clear,
      title: server?.name ?? '',
      titleMenuItems: [
        for (final other in servers)
          if (other.id != serverId)
            PopupMenuItem(
              label: other.name,
              onPressed: () => _switchServer(other.id),
            ),
      ],
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.refresh,
          tooltip: appLocalizations.refresh,
          isLoading: _refreshing || firstLoad,
          onPressed: _refresh,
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
                  onPressed: () => _refreshLocalSubscriptions(server),
                ),
              PopupMenuItem(
                glyph: AppGlyphs.reset,
                label: appLocalizations.restartXray,
                onPressed: _restartXray,
              ),
              PopupMenuItem(
                danger: true,
                glyph: AppGlyphs.delete,
                label: appLocalizations.remove,
                onPressed: () => _remove(server),
              ),
            ],
      body: server == null
          ? const SizedBox.shrink()
          : _buildDesktop(appLocalizations, server, overview),
    );
    return PanelBackdrop(child: scaffold);
  }
}

bool _firstLoad(AsyncValue<PanelOverview> overview) =>
    overview.isLoading && !overview.hasValue && !overview.hasError;

/// The body under a floating dock, placed as the home page places its own.
class _DockFrame extends StatelessWidget {
  const _DockFrame({
    required this.docked,
    required this.dock,
    required this.child,
  });

  final bool docked;
  final Widget dock;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: BottomInsetScope(
            inset: docked ? NavigationDock.insetOf(context) : 0,
            child: MediaQuery.removePadding(
              context: context,
              removeBottom: docked,
              child: child,
            ),
          ),
        ),
        PositionedDirectional(
          start: 0,
          end: 0,
          bottom: 0,
          child: AnimatedVisibility.bottomNavigation(
            visible: docked,
            child: BarItemPresence.foot(
              child: MediaQuery.removePadding(
                context: context,
                removeTop: true,
                removeLeft: true,
                removeRight: true,
                child: dock,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A section of the desktop: off stage, still and out of focus while another
/// shows, so what it polls waits for its return.
class _TabSlot extends StatelessWidget {
  const _TabSlot({
    super.key,
    required this.active,
    required this.pageActive,
    required this.opacity,
    required this.child,
  });

  final bool active;

  /// Whether the desktop's page shows, which a section can only narrow.
  final bool pageActive;
  final Animation<double> opacity;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Offstage(
      offstage: !active,
      child: PageActivityScope(
        isActive: active && pageActive,
        child: TickerMode(
          enabled: active,
          child: ExcludeFocus(
            excluding: !active,
            child: FadeTransition(opacity: opacity, child: child),
          ),
        ),
      ),
    );
  }
}

const _pollInterval = Duration(seconds: 30);

/// Asks a panel that never answered again as the desktop comes into view and
/// every 30 seconds; once it has, the overview asks while it shows.
class _UnansweredPolling extends ConsumerStatefulWidget {
  const _UnansweredPolling({
    required this.serverId,
    required this.answered,
    required this.child,
  });

  final String serverId;
  final bool answered;
  final Widget child;

  @override
  ConsumerState<_UnansweredPolling> createState() => _UnansweredPollingState();
}

class _UnansweredPollingState extends ConsumerState<_UnansweredPolling>
    with
        WidgetsBindingObserver,
        ActivePollingMixin<_UnansweredPolling>,
        RouteMotionHoldMixin<_UnansweredPolling> {
  @override
  Duration get pollInterval => _pollInterval;

  @override
  bool get canPoll => super.canPoll && !widget.answered;

  @override
  void didUpdateWidget(_UnansweredPolling oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.answered != widget.answered) {
      restartPolling();
    }
  }

  @override
  Future<void> poll(PollGuard isCurrent) =>
      _askAgain(this, ref, widget.serverId, isCurrent);

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<void> _askAgain(
  RouteMotionHoldMixin hold,
  WidgetRef ref,
  String serverId,
  PollGuard isCurrent,
) async {
  await whenNothingAnimates();
  if (!isCurrent()) {
    return;
  }
  hold.updateWhenRouteSettled(
    () => panelAskAgain(ref, serverId, [
      panelOverviewProvider(serverId),
      panelHostHealthProvider(serverId),
    ]),
  );
}

const _sshKeyGuideUrl = 'https://fand.dev/go/mintyx-ssh-key';

/// What the panel and its host report, asked again as it comes into view and
/// every 30 seconds while in view and still; a failed answer keeps the last
/// on show. Its visitor count and traffic follow the visitor list.
class _PanelOverview extends ConsumerStatefulWidget {
  const _PanelOverview({
    required this.serverId,
    required this.fresh,
    required this.onOpenTab,
  });

  final String serverId;

  /// Whether it first shows an answer just given, which asking at once would
  /// only repeat.
  final bool fresh;
  final ValueChanged<PanelDesktopTab> onOpenTab;

  @override
  ConsumerState<_PanelOverview> createState() => _PanelOverviewState();
}

class _PanelOverviewState extends ConsumerState<_PanelOverview>
    with
        WidgetsBindingObserver,
        ActivePollingMixin<_PanelOverview>,
        RouteMotionHoldMixin<_PanelOverview> {
  late var _askOnShow = !widget.fresh;

  @override
  Duration get pollInterval => _pollInterval;

  @override
  Future<void> poll(PollGuard isCurrent) async {
    if (!_askOnShow) {
      _askOnShow = true;
      return;
    }
    await _askAgain(this, ref, widget.serverId, isCurrent);
  }

  @override
  Widget build(BuildContext context) {
    final serverId = widget.serverId;
    final server = ref.watch(panelServerProvider(serverId));
    final overview = ref.watch(panelOverviewProvider(serverId));
    final lines = ref.watch(panelLinesProvider(serverId));
    final visitors = ref.watch(panelVisitorsProvider(serverId));
    final sshPasswordLogin = ref
        .watch(panelSshPasswordLoginProvider(serverId))
        .value;
    if (server == null) {
      return const SizedBox.shrink();
    }
    final error = overview.hasValue ? overview.error : null;
    return PanelVisitorsPolling(
      serverId: serverId,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: context.listInsets.page().copyWith(
              top: context.sectionsTopPadding,
              bottom: 16 + context.bottomInset,
            ),
            sliver: SliverMainAxisGroup(
              slivers: [
                if (error case final error?)
                  SliverToBoxAdapter(
                    child: _Unanswered(server: server, error: error),
                  ),
                if (overview.value case final overview?)
                  SliverToBoxAdapter(
                    child: _Overview(
                      server: server,
                      overview: overview,
                      lines: lines.value,
                      visitors: visitors.value,
                      atTop: error == null,
                      onOpenTab: widget.onOpenTab,
                    ),
                  ),
                SliverToBoxAdapter(child: _Host(serverId: serverId)),
                if (sshPasswordLogin == 'on')
                  const SliverToBoxAdapter(child: _SshPasswordWarning()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The panel's own reason, unless it only says the pairing is gone, which
/// "needs pairing again" already does.
String? _pairingCause(AppLocalizations appLocalizations, Object error) =>
    panelPairingIssueOf(error) == PanelPairingIssue.missing
    ? null
    : userFacingErrorMessage(error, appLocalizations);

class _Unanswered extends StatelessWidget {
  const _Unanswered({required this.server, required this.error});

  final PanelServer server;
  final Object error;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final needsPairing = panelPairingIssueOf(error) != null;
    final cause = needsPairing
        ? _pairingCause(appLocalizations, error)
        : userFacingErrorMessage(error, appLocalizations);
    final hint = needsPairing
        ? panelRepairHint(appLocalizations, server)
        : null;
    final command = hint?.command;
    return generateSection(
      atTop: true,
      items: [
        DecorationListItem(
          alignment: ListRowAlignment.top,
          leading: GlyphIcon(AppGlyphs.error, color: context.colorScheme.error),
          title: Text(
            needsPairing
                ? appLocalizations.panelNeedsPairing
                : appLocalizations.panelUnreachable,
          ),
          subtitle: cause == null ? null : Text(cause),
        ),
        if (hint != null)
          DecorationListItem(
            alignment: ListRowAlignment.top,
            title: Text(hint.text),
            subtitle: command == null ? null : SelectableText(command),
            trailing: command == null
                ? null
                : DetailButton(
                    glyph: AppGlyphs.copy,
                    tooltip: appLocalizations.copy,
                    onPressed: () => dialogs.copy(command),
                  ),
          ),
      ],
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({
    required this.server,
    required this.overview,
    required this.lines,
    required this.visitors,
    required this.atTop,
    required this.onOpenTab,
  });

  final PanelServer server;
  final PanelOverview overview;
  final List<PanelLine>? lines;

  /// Fresher than the status, whose counts and traffic sum these visitors.
  final List<PanelVisitor>? visitors;
  final bool atTop;
  final ValueChanged<PanelDesktopTab> onOpenTab;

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
    Widget opens(String text) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [value(text), const DisclosureIndicator()],
    );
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
      atTop: atTop,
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
          trailing: opens(switch (lines) {
            final lines? => appLocalizations.panelLinesSummary(
              lines.length,
              lines.where((line) => line.enabled).length,
              lines.where((line) => line.exitId != null).length,
            ),
            null => '${status.lineCount}',
          }),
          onPressed: () => onOpenTab(PanelDesktopTab.lines),
        ),
        DecorationListItem(
          title: Text(appLocalizations.panelVisitors),
          trailing: opens(switch (visitors) {
            final visitors? =>
              '${visitors.where((visitor) => visitor.isEnabled).length} / '
                  '${visitors.length}',
            null => '${status.activeClientCount} / ${status.clientCount}',
          }),
          onPressed: () => onOpenTab(PanelDesktopTab.visitors),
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

String _uptime(AppLocalizations appLocalizations, int seconds) {
  final minutes = seconds ~/ 60;
  final hours = minutes ~/ 60;
  final days = hours ~/ 24;
  if (days > 0) {
    return appLocalizations.panelHostUptimeDays(days, hours % 24);
  }
  if (hours > 0) {
    return appLocalizations.panelHostUptimeHours(hours, minutes % 60);
  }
  return appLocalizations.panelHostUptimeMinutes(minutes);
}

/// How the server's own machine is doing; not there for a panel too old to
/// tell.
class _Host extends ConsumerWidget {
  const _Host({required this.serverId});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final answer = ref.watch(panelHostHealthProvider(serverId));
    if (!answer.hasValue) {
      return generateSection(
        title: appLocalizations.panelHost,
        items: [panelSectionNote(context, error: answer.error)],
      );
    }
    final health = answer.value;
    if (health == null) {
      return const SizedBox.shrink();
    }
    final colorScheme = context.colorScheme;
    final secondary = AppTextStyle.body.of(context).toLight;
    String? level(String kind, [String? target]) {
      final levels = {
        for (final issue in health.issues)
          if (issue.kind == kind && (target == null || issue.target == target))
            issue.level,
      };
      return levels.contains('danger')
          ? 'danger'
          : levels.contains('warn')
          ? 'warn'
          : null;
    }

    Widget row(String title, String? text, {String? level}) {
      return DecorationListItem(
        title: Text(title),
        trailing: Text(
          text ?? appLocalizations.panelHostUnavailable,
          style: secondary.merge(
            TextStyle(
              color: switch (level) {
                'danger' => colorScheme.error,
                'warn' => colorScheme.warning,
                _ => null,
              },
            ),
          ),
        ),
      );
    }

    final load = health.load;
    final cpus = health.cpus;
    final (memAvailable, memTotal) = (health.memAvailable, health.memTotal);
    final hints = [
      if (level('disk') == 'danger') appLocalizations.panelHostDiskFullHint,
      if (level('memory') == 'danger') appLocalizations.panelHostMemoryOutHint,
    ].join('\n');
    return generateSection(
      title: appLocalizations.panelHost,
      footer: hints.isEmpty ? null : hints,
      items: [
        row(appLocalizations.panelHostUptime, switch (health.uptimeSec) {
          final seconds? => _uptime(appLocalizations, seconds),
          null => null,
        }),
        row(
          appLocalizations.panelHostLoad,
          load == null || load.isEmpty
              ? null
              : [
                  load.map((value) => value.toStringAsFixed(2)).join(' / '),
                  if (cpus != null) appLocalizations.panelHostCpus(cpus),
                ].join(' · '),
          level: level('load'),
        ),
        row(
          appLocalizations.panelHostMemory,
          memAvailable == null || memTotal == null
              ? null
              : appLocalizations.panelHostMemoryValue(
                  memAvailable.traffic.show,
                  memTotal.traffic.show,
                ),
          level: level('memory'),
        ),
        if (health.disks.isEmpty)
          row(appLocalizations.panelHostDisks, null)
        else
          for (final disk in health.disks)
            row(
              appLocalizations.panelHostDisk(disk.mount),
              appLocalizations.panelHostDiskValue(
                disk.free.traffic.show,
                disk.total.traffic.show,
              ),
              level: level('disk', disk.mount),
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

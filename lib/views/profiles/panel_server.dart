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
import 'package:fl_clash/views/profiles/panel/overview_board.dart';
import 'package:fl_clash/views/profiles/panel/quick_open.dart';
import 'package:fl_clash/views/profiles/panel/visitors.dart';
import 'package:fl_clash/views/profiles/panel/visitors_detail.dart';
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
  PanelServerView({super.key, required this.serverId});

  final String serverId;

  /// Kept on the widget: the mobile layout reopens the page from this one.
  final _place = _PanelDesktopPlace();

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

  late var _serverId = widget._place.serverId ?? widget.serverId;
  late var _tab = widget._place.tab;
  late var _visited = {_tab};
  String? _refreshingId;

  bool? _hadOverview;
  var _justAnswered = false;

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
      _tab = widget._place.tab = tab;
      _visited = {..._visited, tab};
    });
    _fadeInContent();
  }

  void _openManagePage(PanelManagePage page) {
    unawaited(BaseNavigator.push(context, page.page(_serverId)));
  }

  /// Takes the desktop where quick open's pick lies: a line or a visitor
  /// opens over its own section.
  Future<void> _quickOpen() async {
    final serverId = _serverId;
    final target = await showPanelQuickOpen(context, serverId: serverId);
    if (!mounted || target == null || serverId != _serverId) {
      return;
    }
    final server = ref.read(panelServerProvider(serverId));
    if (server == null) {
      return;
    }
    switch (target) {
      case PanelQuickOpenTab(:final tab):
        _selectTab(tab);
      case PanelQuickOpenPage(:final page):
        _openManagePage(page);
      case PanelQuickOpenLine(:final lineId):
        _selectTab(PanelDesktopTab.lines);
        final line = ref
            .read(panelLineListProvider(serverId))
            .value
            ?.lines
            .where((line) => line.id == lineId)
            .firstOrNull;
        if (line != null) {
          unawaited(openPanelLineEditor(context, server, line: line));
        }
      case PanelQuickOpenVisitor(:final visitorId):
        _selectTab(PanelDesktopTab.visitors);
        unawaited(
          BaseNavigator.push(
            context,
            PanelVisitorView(serverId: serverId, visitorId: visitorId),
          ),
        );
      case PanelQuickOpenServer(:final serverId):
        _switchServer(serverId);
    }
  }

  /// Keeps the route and the section, and builds only that section anew.
  void _switchServer(String serverId) {
    if (serverId == _serverId) {
      return;
    }
    setState(() {
      _serverId = widget._place.serverId = serverId;
      _visited = {_tab};
      _hadOverview = null;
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
    if (pressed(LogicalKeyboardKey.keyK)) {
      unawaited(_quickOpen());
      return true;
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
    PanelDesktopTab.overview => PanelOverviewBoard(
      serverId: server.id,
      fresh: _justAnswered,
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
    if (server != null) {
      _justAnswered = _hadOverview == false && overview.hasValue;
      _hadOverview = overview.hasValue;
      _docked = overview.hasValue || (_docked && firstLoad);
    }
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
        if (_docked)
          IconButtonData(
            glyph: AppGlyphs.search,
            tooltip: appLocalizations.panelQuickOpen,
            onPressed: _quickOpen,
          ),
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

class _PanelDesktopPlace {
  String? serverId;
  var tab = PanelDesktopTab.overview;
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

/// The panel's own reason, unless it only says the pairing is gone, which
/// "needs pairing again" already does.
String? _pairingCause(AppLocalizations appLocalizations, Object error) =>
    panelPairingIssueOf(error) == PanelPairingIssue.missing
    ? null
    : userFacingErrorMessage(error, appLocalizations);

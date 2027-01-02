import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/retired_settings.dart';
import 'package:fl_clash/common/root_certificates.dart';
import 'package:fl_clash/common/system_dns.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/fingerprint.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/site_rules.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/retired_notice.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class AppStateManager extends ConsumerStatefulWidget {
  final Widget child;

  const AppStateManager({super.key, required this.child});

  @override
  ConsumerState<AppStateManager> createState() => _AppStateManagerState();
}

class _AppStateManagerState extends ConsumerState<AppStateManager>
    with WidgetsBindingObserver {
  var _warned = false;
  var _isTelling = false;
  final _told = <RetiredFeature>{};
  final _troubles = <String>{};
  late final bool _startedUnsaved;

  @override
  void initState() {
    super.initState();
    _startedUnsaved = ref.read(siteRuleListProvider).notSaved;
    WidgetsBinding.instance.addObserver(this);
    // A desktop build started to the tray mounts while hidden, and a paused
    // render never runs a post-frame callback.
    scheduleMicrotask(() {
      if (mounted) {
        _updateVisible(WidgetsBinding.instance.lifecycleState);
      }
    });
    ref.listenManual(configProvider, (prev, next) {
      if (prev != next) {
        ref.read(storeActionProvider.notifier).savePreferencesDebounce();
      }
    });
    ref.listenManual(needUpdateGroupsProvider, (prev, next) {
      if (prev != next) {
        ref.read(proxiesActionProvider.notifier).updateGroupsDebounce();
      }
    });
    ref.listenManual(isStartProvider, (_, running) {
      if (running) unawaited(_warnOfAcademicChannel());
    });
    ref
      ..listenManual(canTellProvider, (_, _) => _tell(), fireImmediately: true)
      ..listenManual(upgradeActionProvider, (_, _) => _tell())
      ..listenManual(
        siteRuleListProvider.select((it) => (it.damaged, it.lostBlock)),
        (_, _) => _tell(),
      );
    if (system.isMacOS && !safeModeBuild) {
      unawaited(restoreLegacySystemDns());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Each thing once a run, even when nobody confirmed it.
  void _tell() {
    if (!ref.read(canTellProvider)) return;
    final l = currentAppLocalizations;
    final SiteRulesState(:damaged, :lostBlock, :notSaved) = ref.read(
      siteRuleListProvider,
    );
    for (final trouble in [
      if (damaged) l.siteRulesBroken,
      if (lostBlock) l.siteRulesPartlyRead,
      if (_startedUnsaved && notSaved) l.siteRulesNotSaved,
    ]) {
      if (_troubles.add(trouble)) {
        dialogs.showBanner(
          trouble,
          level: BannerLevel.warning,
          onTap: openSiteRules,
          action: l.retiredSeeRules,
        );
      }
    }
    unawaited(_tellOfRetired());
  }

  Future<void> _tellOfRetired() async {
    final news = ref.read(upgradeActionProvider).difference(_told);
    if (_isTelling || news.isEmpty) return;
    _isTelling = true;
    _told.addAll(news);
    try {
      if (await tellOfRetired(ref, news)) _told.removeAll(news);
    } catch (error) {
      commonPrint.log(compactError(error), logLevel: LogLevel.warning);
    }
    _isTelling = false;
    if (mounted) _tell();
  }

  /// Once a run, as the tunnel starts: people count on it to hide what they do.
  Future<void> _warnOfAcademicChannel() async {
    if (_warned) return;
    final List<RootCertificate>? roots;
    try {
      roots = await ref.read(systemIdentityHostProvider)?.rootCertificates();
    } on Object catch (error) {
      commonPrint.log(compactError(error), logLevel: LogLevel.warning);
      return;
    }
    if (!mounted || _warned || !(roots?.any(isAcademicChannelRoot) ?? false)) {
      return;
    }
    _warned = true;
    final l = currentAppLocalizations;
    final looks = await dialogs.showMessage(
      title: l.fingerprintRootAlert,
      message: TextSpan(text: l.fingerprintRootChannelTip),
      confirmText: l.view,
    );
    if (looks == true && mounted) {
      ref.read(currentPageLabelProvider.notifier).toPage(PageLabel.fingerprint);
    }
  }

  void _updateVisible(AppLifecycleState? state) {
    ref.read(appVisibleProvider.notifier).shown = switch (state) {
      null || AppLifecycleState.resumed || AppLifecycleState.inactive => true,
      AppLifecycleState.hidden ||
      AppLifecycleState.paused ||
      AppLifecycleState.detached => false,
    };
  }

  @override
  Future<void> didChangeAppLifecycleState(AppLifecycleState state) async {
    _updateVisible(state);
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.resumed) {
      unawaited(ref.read(siteRuleListProvider.notifier).retrySaving());
    }
    if (state == AppLifecycleState.resumed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        ref.read(routeTrackerProvider.notifier).markResumed();
      });
    }
  }

  @override
  void didChangePlatformBrightness() {
    ref.read(themeActionProvider.notifier).updateBrightness();
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}

class AppEnvManager extends ConsumerWidget {
  final Widget child;

  const AppEnvManager({super.key, required this.child});

  String? _bannerMessage({required bool safeMode}) {
    if (safeMode) {
      return 'SAFE MODE';
    }
    if (!globalState.isPre) {
      return null;
    }
    return kDebugMode ? 'DEBUG' : globalState.appEnv.toUpperCase();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final message = _bannerMessage(safeMode: ref.watch(safeModeProvider));
    if (message == null) {
      return child;
    }
    return Banner(
      message: message,
      location: BannerLocation.topEnd,
      child: child,
    );
  }
}

class _Sidebar extends ConsumerWidget {
  const _Sidebar({
    required this.items,
    required this.currentIndex,
    required this.viewMode,
    required this.onSelected,
  });

  final List<NavigationItem> items;
  final int currentIndex;
  final ViewMode viewMode;
  final void Function(int index) onSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canExpand = canExpandSidebar(viewMode);
    final sidebarExpanded = ref.watch(
      appSettingProvider.select((state) => state.sidebarExpanded),
    );
    final version = ref.watch(versionProvider);
    return NavigationSidebar(
      destinations: [
        for (final item in items)
          SidebarDestination(glyph: item.glyph, label: item.label.label),
      ],
      selectedIndex: currentIndex,
      expanded: canExpand && sidebarExpanded,
      onSelected: onSelected,
      onToggle: canExpand
          ? () {
              ref
                  .read(appSettingProvider.notifier)
                  .update(
                    (state) =>
                        state.copyWith(sidebarExpanded: !state.sidebarExpanded),
                  );
            }
          : null,
      windowControls: windowControlsOverSidebar(
        isMacOS: system.isMacOS,
        version: version,
      ),
    );
  }
}

class AppSidebarContainer extends ConsumerWidget {
  final Widget child;

  const AppSidebarContainer({super.key, required this.child});

  void _updateSideBarWidth(WidgetRef ref, double contentWidth) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(sideWidthProvider.notifier).value =
          ref.read(viewSizeProvider.select((state) => state.width)) -
          contentWidth;
    });
  }

  void _handleToPage(WidgetRef ref, PageLabel pageLabel) {
    final focusNode = FocusManager.instance.primaryFocus;
    final focusContext = focusNode?.context;
    final preserveNavigationFocus =
        focusContext?.findAncestorWidgetOfExactType<NavigationSidebar>() !=
        null;
    ref.read(currentPageLabelProvider.notifier).toPage(pageLabel);
    if (!preserveNavigationFocus || focusNode == null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (focusNode.context != null && focusNode.canRequestFocus) {
        focusNode.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final navigationState = ref.watch(navigationStateProvider);
    final navigationItems = navigationState.navigationItems;
    final viewMode = navigationState.viewMode;
    final currentIndex = navigationState.currentIndex;
    final page = SurfaceLevel.page.colorOf(context.colorScheme);
    final chrome = context.colorScheme.chromeSurface;
    void onSelected(int index) {
      _handleToPage(ref, navigationItems[index].label);
    }

    final hasSidebar = viewMode != ViewMode.mobile;
    final isLtr = Directionality.of(context) == TextDirection.ltr;
    return Container(
      color: page,
      child: Row(
        children: [
          AnimatedVisibility.sidebar(
            visible: hasSidebar,
            child: Surface(
              color: chrome,
              shape: BorderDirectional(end: Divider.createBorderSide(context)),
              child: MediaQuery.removePadding(
                context: context,
                removeLeft: !isLtr,
                removeRight: isLtr,
                child: _Sidebar(
                  items: navigationItems,
                  currentIndex: currentIndex,
                  viewMode: viewMode,
                  onSelected: onSelected,
                ),
              ),
            ),
          ),
          Expanded(
            flex: 1,
            child: ClipRect(
              child: LayoutBuilder(
                builder: (_, constraints) {
                  _updateSideBarWidth(ref, constraints.maxWidth);
                  return MediaQuery.removePadding(
                    context: context,
                    removeLeft: hasSidebar && isLtr,
                    removeRight: hasSidebar && !isLtr,
                    child: child,
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

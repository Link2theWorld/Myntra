part of '../state.dart';

/// The tunnel takes every app by itself, so the desktop app opens the local
/// port only for what was set to use it.
@riverpod
bool localPortClosed(Ref ref) {
  final core = ref.watch(coreHandlerProvider);
  return system.isDesktop &&
      !ref.watch(safeModeProvider) &&
      core.guardsTraffic &&
      !ref.watch(networkSettingProvider.select((state) => state.usesLocalPort));
}

/// Behind the tunnel the system proxy has nothing to add. Without it, it is
/// the only way in, so taking it away would let programs out directly.
@riverpod
bool systemProxyUsed(Ref ref) =>
    ref.watch(networkSettingProvider.select((state) => state.systemProxy)) &&
    ref.watch(coreGuardStateProvider) != GuardState.protected;

/// Whether a phone's own requests have its tunnel to go through.
@riverpod
bool phoneTunnelUp(Ref ref) =>
    ref.watch(coreHandlerProvider).hostOwnsTun &&
    ref.watch(isRunUpProvider) &&
    !ref.watch(safeModeProvider) &&
    ref.watch(coreGuardStateProvider) != GuardState.blocked &&
    ref.watch(
      runRecoveryProvider.select((state) => state.phase == RecoveryPhase.none),
    );

@riverpod
UpdateParams updateParams(Ref ref) {
  final authentication = ref.watch(
    networkSettingProvider.select((state) => state.authentication),
  );
  final options = ref.watch(coreOptionsProvider);
  final params = ref.watch(
    patchClashConfigProvider.select(
      (state) => state.toUpdateParams(
        authentication: authentication.credentials,
        options: options,
      ),
    ),
  );
  return ref.watch(localPortClosedProvider)
      ? params.copyWith(mixedPort: 0)
      : params;
}

@riverpod
CoreOptions coreOptions(Ref ref) {
  final delayTestTimeout = ref.watch(
    appSettingProvider.select((state) => state.delayTestTimeout),
  );
  return CoreOptions(
    testUrl: defaultTestUrl,
    delayTestTimeout: delayTestTimeout,
  );
}

@riverpod
({PatchClashConfig patchConfig, bool appendSystemDns, bool bypassPrivateRoute})
setupPatch(Ref ref) {
  final isConcord = ref.watch(coreHandlerProvider).isConcord;
  return (
    patchConfig: ref.watch(
      patchClashConfigProvider.select(
        // Concord takes a routing change as new rules, not as a live patch.
        (state) => isConcord && state.mode == Mode.rule
            ? state.setupOnly.copyWith(mode: Mode.rule)
            : state.setupOnly,
      ),
    ),
    appendSystemDns: ref.watch(
      networkSettingProvider.select((state) => state.appendSystemDns),
    ),
    // Android's VPN service takes it on its next start instead.
    bypassPrivateRoute:
        system.isDesktop &&
        ref.watch(
          networkSettingProvider.select((state) => state.bypassPrivateRoute),
        ),
  );
}

@riverpod
TrayState trayState(Ref ref) {
  final isStart = ref.watch(runTimeProvider.select((state) => state != null));
  final clashConfig = ref.watch(
    patchClashConfigProvider.select(
      (state) => (
        mode: state.mode,
        mixedPort: state.mixedPort,
        tunEnable: state.tun.enable,
      ),
    ),
  );
  final appSetting = ref.watch(
    appSettingProvider.select(
      (state) => (
        autoLaunch: state.autoLaunch,
        showTrayTitle: state.showTrayTitle,
        monochromeTrayIcon: state.monochromeTrayIcon,
        protectionPaused: state.protectionPaused,
      ),
    ),
  );
  final groups = ref.watch(currentGroupsStateProvider).value;
  final selectedMap = ref.watch(selectedMapProvider);
  final safeMode = ref.watch(safeModeProvider);
  final hotKeys = _trayHotKeys(ref);

  return TrayState(
    mode: clashConfig.mode,
    port: clashConfig.mixedPort,
    autoLaunch: appSetting.autoLaunch,
    tunEnable: clashConfig.tunEnable,
    isStart: isStart,
    groups: groups,
    selectedMap: selectedMap,
    showTrayTitle: appSetting.showTrayTitle,
    monochromeTrayIcon: appSetting.monochromeTrayIcon,
    guardState: ref.watch(lostRunBlockedProvider)
        ? GuardState.blocked
        : ref.watch(coreGuardStateProvider),
    recovery: ref.watch(runRecoveryProvider.select((state) => state.phase)),
    webHeld: ref.watch(lostRunWebHeldProvider),
    serverGone: ref.watch(serverGoneProvider),
    protectionPaused: appSetting.protectionPaused,
    unprotected: ref.watch(unprotectedProvider),
    strict: ref.watch(strictHoldsProvider),
    safeMode: safeMode,
    hotKeys: hotKeys,
  );
}

/// An administrator let traffic out past the strict block, as the Core says.
@riverpod
bool strictOpened(Ref ref) =>
    ref.watch(strictHoldsProvider) &&
    !ref.watch(isStartProvider) &&
    ref.watch(coreStatusProvider) == CoreStatus.connected &&
    ref.watch(coreGuardStateProvider) == GuardState.off;

/// Whether the block still holds the machine for a run its Core lost. With the
/// Core gone, one that lets out only its TUN lets out nothing.
@riverpod
bool lostRunBlocked(Ref ref) =>
    ref.watch(
      runRecoveryProvider.select((state) => state.phase != RecoveryPhase.none),
    ) &&
    const {
      GuardState.protected,
      GuardState.blocked,
    }.contains(ref.watch(coreGuardStateProvider));

/// Whether the system proxy, left on a closed port, is what holds a lost run's
/// traffic: a browser's, and no other program's.
@riverpod
bool lostRunWebHeld(Ref ref) =>
    ref.watch(
      runRecoveryProvider.select((state) => state.phase != RecoveryPhase.none),
    ) &&
    !ref.watch(lostRunBlockedProvider) &&
    !ref.watch(systemProxyFailedProvider) &&
    ref.watch(networkSettingProvider.select((state) => state.systemProxy));

/// Off the TUN without the pause the user chose. A strict block holding a
/// stopped run lets nothing out, and before init the start-up run is undecided.
@riverpod
bool unprotected(Ref ref) =>
    system.isDesktop &&
    !ref.watch(safeModeProvider) &&
    ref.watch(initProvider) &&
    !ref.watch(isStartProvider) &&
    !ref.watch(strictHoldsProvider) &&
    !ref.watch(lostRunBlockedProvider) &&
    !ref.watch(appSettingProvider.select((state) => state.protectionPaused));

/// A restart lets traffic out directly until Myntra connects, though the user
/// did not pause protection.
@riverpod
bool restartUnguarded(Ref ref) =>
    ref.watch(noBootGuardProvider) &&
    !ref.watch(safeModeProvider) &&
    !ref.watch(appSettingProvider.select((state) => state.protectionPaused));

Map<HotAction, HotKeyAction> _trayHotKeys(Ref ref) {
  final failures = ref.watch(hotKeyFailuresProvider);
  return {
    for (final hotKeyAction in ref.watch(hotKeyActionsProvider))
      if (isValidHotKey(hotKeyAction.modifiers, hotKeyAction.key) &&
          !failures.containsKey(hotKeyAction.action))
        hotKeyAction.action: hotKeyAction,
  };
}

/// Measured delays of the proxies the tray lists, by group and then proxy
/// name. Resolved like a proxy card, so a nested group shows its selection.
@riverpod
Map<String, Map<String, int>> trayDelays(Ref ref) {
  final delayMap = ref.watch(delayDataSourceProvider);
  if (delayMap.isEmpty) {
    return const {};
  }
  final groups = ref.watch(currentGroupsStateProvider).value;
  final allGroups = ref.watch(groupsProvider);
  final groupsByName = ref.watch(groupsByNameProvider);
  final selectedMap = ref.watch(selectedMapProvider);
  final realStates = <String, SelectedProxyState>{};
  final trimmedDefaultUrl = defaultTestUrl.trim();
  final delays = <String, Map<String, int>>{};
  for (final group in groups) {
    final groupTestUrl = group.testUrl?.trim();
    final testUrl = groupTestUrl != null && groupTestUrl.isNotEmpty
        ? groupTestUrl
        : trimmedDefaultUrl;
    final defaultDelays = delayMap[testUrl] ?? const <String, int?>{};
    final groupDelays = <String, int>{};
    for (final proxy in group.all) {
      final int delay;
      if (proxy.name.isEmpty || !groupsByName.containsKey(proxy.name)) {
        delay = defaultDelays[proxy.name] ?? 0;
      } else {
        delay = computeProxyDelayState(
          proxyName: proxy.name,
          testUrl: testUrl,
          groups: allGroups,
          selectedMap: selectedMap,
          delayMap: delayMap,
          groupsByName: groupsByName,
          realStates: realStates,
        ).delay;
      }
      if (delay != 0) {
        groupDelays[proxy.name] = delay;
      }
    }
    if (groupDelays.isNotEmpty) {
      delays[group.name] = groupDelays;
    }
  }
  return delays;
}

@riverpod
TrayTitleState trayTitleState(Ref ref) {
  final showTrayTitle = ref.watch(
    appSettingProvider.select((state) => state.showTrayTitle),
  );
  final traffic = ref.watch(
    trafficsProvider.select((state) => state.list.safeLast(const Traffic())),
  );
  return TrayTitleState(showTrayTitle: showTrayTitle, traffic: traffic);
}

@riverpod
HotKeyAction getHotKeyAction(Ref ref, HotAction hotAction) {
  return ref.watch(
    hotKeyActionsProvider.select((state) {
      final index = state.indexWhere((item) => item.action == hotAction);
      return index != -1 ? state[index] : HotKeyAction(action: hotAction);
    }),
  );
}

@riverpod
SharedState sharedState(Ref ref) {
  ref.watch(loadedLocaleProvider);
  final currentProfile = ref.watch(
    currentProfileProvider.select(
      (state) => CurrentProfileSelectorState(
        label: state?.label ?? '',
        selectedMap: state?.selectedMap ?? {},
      ),
    ),
  );
  final appSetting = ref.watch(
    appSettingProvider.select(
      (state) => (showStopAction: state.showNotificationStopAction),
    ),
  );
  final currentProfileName = currentProfile.label;
  final selectedMap = currentProfile.selectedMap;
  return SharedState(
    currentProfileName: currentProfileName,
    showStopAction: appSetting.showStopAction,
    stopText: currentAppLocalizations.stop,
    heldText: currentAppLocalizations.runLostBlocked,
    heldRetryingText: currentAppLocalizations.runReconnectingBlocked,
    reconnectText: currentAppLocalizations.reconnect,
    stopTip: currentAppLocalizations.stopVpn,
    startTip: currentAppLocalizations.startVpn,
    localNetworkTip: currentAppLocalizations.localNetworkDeniedTip,
    setupParams: SetupParams(
      selectedMap: selectedMap,
      options: ref.watch(coreOptionsProvider),
    ),
    vpnOptions: ref.watch(vpnOptionsProvider).value,
  );
}

@Riverpod(keepAlive: true)
Future<List<String>> vpnRouteAddress(Ref ref) async {
  final routes = ref.watch(
    patchClashConfigProvider.select(
      (state) => Tun(
        routeAddress: state.tun.routeAddress,
        routeExcludeAddress: state.tun.routeExcludeAddress,
      ),
    ),
  );
  final bypassPrivateRoute = ref.watch(
    networkSettingProvider.select((state) => state.bypassPrivateRoute),
  );
  return routes.vpnRouteAddress(bypassPrivateRoute: bypassPrivateRoute);
}

@Riverpod(keepAlive: true)
Future<VpnOptions> vpnOptions(Ref ref) async {
  final networkSetting = ref.watch(
    networkSettingProvider.select(
      (state) => (
        bypassDomain: state.bypassDomain,
        authenticated: state.authentication.credentials.isNotEmpty,
      ),
    ),
  );
  final clashConfig = ref.watch(
    patchClashConfigProvider.select(
      (state) => (tun: state.tun, mixedPort: state.mixedPort),
    ),
  );
  final vpnSetting = ref.watch(vpnSettingProvider);
  final safeMode = ref.watch(safeModeProvider);
  final routeAddress = ref.watch(vpnRouteAddressProvider.future);
  final tun = clashConfig.tun;
  return VpnOptions(
    enable: !safeMode,
    stack: tun.stack.name,
    // VpnService.setHttpProxy cannot carry credentials, so an authenticated
    // mixed port is left to TUN instead of declared as the system proxy.
    systemProxy:
        vpnSetting.systemProxy && !networkSetting.authenticated && !safeMode,
    port: clashConfig.mixedPort,
    ipv6: vpnSetting.ipv6,
    dnsHijacking: vpnSetting.dnsHijacking,
    accessControlProps: vpnSetting.accessControlProps,
    bypassDomain: networkSetting.bypassDomain,
    routeAddress: await routeAddress,
    mtu: tun.mtu,
    congestionController: tun.congestionController,
    killSwitch: system.isIOS && vpnSetting.killSwitch,
  );
}

@riverpod
class AccessControlState extends _$AccessControlState
    with AutoDisposeNotifierMixin {
  /// A draft of the saved props, which the access page edits until it saves.
  @override
  AccessControlProps build() =>
      ref.read(vpnSettingProvider.select((state) => state.accessControlProps));
}

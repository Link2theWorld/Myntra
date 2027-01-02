part of '../action.dart';

typedef _PhoneVpn = ({
  VpnOptions options,
  VpnProps vpn,
  PatchClashConfig patch,
  NetworkProps network,
});

/// What a phone's VPN service tells of its run, which it never lets go of by
/// itself: it keeps the old settings where new ones fail, or holds traffic.
@Riverpod(keepAlive: true)
class PhoneRunAction extends _$PhoneRunAction {
  _PhoneVpn? _sent;
  _PhoneVpn? _running;
  int? _appliedProfileId;
  bool _movesApps = false;
  GuardState? _guardBefore;

  SetupAction get _setup => ref.read(setupActionProvider.notifier);

  @override
  void build() {}

  /// A held run counts, as it goes on too whatever becomes of a new config.
  bool get isUp =>
      ref.read(coreHandlerProvider).hostOwnsTun &&
      (ref.read(phoneTunnelUpProvider) || _recovery.active);

  RecoveryAction get _recovery => ref.read(recoveryActionProvider.notifier);

  void onApplied(int? profileId) => _appliedProfileId = profileId;

  void returnToApplied() {
    final applied = _appliedProfileId;
    if (applied == null ||
        !ref.read(profilesProvider).any((profile) => profile.id == applied)) {
      return;
    }
    ref.read(currentProfileIdProvider.notifier).value = applied;
  }

  void onSent(VpnOptions options) => _sent = (
    options: options,
    vpn: ref.read(vpnSettingProvider),
    patch: ref.read(patchClashConfigProvider),
    network: ref.read(networkSettingProvider),
  );

  void onStarted() {
    _running = _sent;
    _settle();
  }

  void onKept() {
    final l = currentAppLocalizations;
    dialogs.showBanner(
      l.settingNotChanged(l.vpnSettingsRefused),
      level: BannerLevel.error,
    );
    final running = _sent = _running;
    _settle();
    if (running == null) return;
    ref.read(runningVpnOptionsProvider.notifier).value = running.options;
    ref.read(vpnSettingProvider.notifier).value = running.vpn;
    ref
        .read(patchClashConfigProvider.notifier)
        .update(
          (state) => state.copyWith(
            tun: running.patch.tun,
            mixedPort: running.patch.mixedPort,
          ),
        );
    ref
        .read(networkSettingProvider.notifier)
        .update(
          (state) => state.copyWith(
            bypassDomain: running.network.bypassDomain,
            bypassPrivateRoute: running.network.bypassPrivateRoute,
          ),
        );
  }

  void onHeld({required bool retrying}) {
    if (!ref.read(isStartProvider)) return;
    _setup._setServiceStarting(true);
    final guard = ref.read(coreGuardStateProvider.notifier);
    _guardBefore ??= ref.read(coreGuardStateProvider);
    guard.value = GuardState.blocked;
    ref.read(runRecoveryProvider.notifier).value = (
      phase: retrying ? RecoveryPhase.reconnecting : RecoveryPhase.gaveUp,
      reason: '',
    );
  }

  /// Android takes new settings in without a gap, but for the apps a run takes.
  /// Any other restart lets go of the VPN, which waits for the user's consent.
  Future<void> applySettings() async {
    if (!_setup.restartsInPlace) {
      if (!await _agreesToGap()) return;
      await _setup.setRunning(false);
      await _setup.setRunning(true);
      return;
    }
    final running = ref.read(runningVpnOptionsProvider);
    final next = await ref.read(vpnOptionsProvider.future);
    final movesApps =
        running != null &&
        running.effective.accessControlProps !=
            next.effective.accessControlProps;
    if (movesApps &&
        await _setup.guardState() != GuardState.protected &&
        !await _agreesToGap()) {
      return;
    }
    await restart(movesApps: movesApps);
  }

  Future<bool> _agreesToGap() async {
    final l = currentAppLocalizations;
    final agreed = await dialogs.showMessage(
      title: l.tip,
      message: TextSpan(text: l.restartGapConfirm),
      confirmText: l.restart,
    );
    return agreed == true;
  }

  /// Starts a run again in place, a held one too.
  Future<void> restart({bool movesApps = false}) =>
      _setup._listenerScheduler.run(() async {
        if (!ref.read(isStartProvider) || ref.read(suspendProvider)) return;
        await ref.read(vpnOptionsProvider.future);
        await service?.syncState(
          ref
              .read(sharedStateProvider)
              .needSyncSharedState
              .copyWith(movesApps: movesApps),
        );
        _movesApps = movesApps;
        try {
          await _setup._setListening(true);
        } finally {
          _movesApps = false;
        }
      });

  /// What a start makes of [options]: a run goes on with the apps it has.
  VpnOptions runnable(VpnOptions options) {
    final running = ref.read(runningVpnOptionsProvider);
    return running == null || _movesApps
        ? options
        : options.copyWith(accessControlProps: running.accessControlProps);
  }

  void tellKept(String reason) {
    _setup._noteProfile(ref.read(currentProfileIdProvider), reason);
    dialogs.showBanner(
      currentAppLocalizations.profileNotApplied(reason),
      level: BannerLevel.error,
    );
  }

  void _unblock() {
    if (_guardBefore case final before?) {
      ref.read(coreGuardStateProvider.notifier).value = before;
      _guardBefore = null;
    }
  }

  void _settle() {
    _setup._setServiceStarting(false);
    _recovery._settle();
  }
}

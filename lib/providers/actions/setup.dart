part of '../action.dart';

enum _SetupTaskResult { completed, handoffToCoreRestart, failed }

typedef _SetupInputs = (
  SetupState,
  PatchClashConfig,
  NetworkProps,
  SetupParams,
  SiteRules,
);

/// What [SiteRules] came to in a profile.
typedef _PlannedSites = ({SiteRules rules, SitePlan plan});

typedef BuiltProfile = ({
  String yaml,
  String md5,
  ConfigCounts counts,
  SetupBase? base,
  _PlannedSites? sites,
});

/// What the Core last took, for a refused change to go back to.
typedef _WorkingSetup = ({
  int? profileId,
  PatchClashConfig patch,
  NetworkProps network,
});

class _RunRequest {
  final bool running;
  final bool initialize;

  /// Adopts a run the Android service has, config and groups alike.
  final bool resume;
  final DateTime? previousStartTime;

  const _RunRequest({
    required this.running,
    required this.initialize,
    required this.resume,
    required this.previousStartTime,
  });
}

const _closestBeats = Duration(milliseconds: 500);

int _nextRunTime(int? shown, Duration elapsed) {
  final rounded = (elapsed.inMilliseconds / 1000).round() * 1000;
  if (shown == null) {
    return rounded;
  }
  final next = shown + 1000;
  return (next - elapsed.inMilliseconds).abs() > 1000 ? rounded : next;
}

@Riverpod(keepAlive: true)
class SetupAction extends _$SetupAction {
  CoreController get _core => ref.read(coreHandlerProvider);

  RecoveryAction get _recovery => ref.read(recoveryActionProvider.notifier);

  PhoneRunAction get _phoneRun => ref.read(phoneRunActionProvider.notifier);

  void Function(String message)? get _onSetupError => _phoneRun.isUp
      ? _phoneRun.tellKept
      : _recovery.reconnecting
      ? _recovery.report
      : null;

  bool get _held => ref.read(runHeldProvider);

  Timer? _runtimeTimer;
  final _setupScheduler = SerialTaskScheduler();
  final _listenerScheduler = SerialTaskScheduler();
  _RunRequest? _latestRunRequest;
  Future<void>? _initialRun;
  DateTime? _startTime;
  DateTime? _runTimeMovedAt;
  var _resumeOnRestart = false;
  ({String digest, SiteOutbounds outbounds})? _outbounds;
  _SetupInputs? _appliedInputs;
  String? _toldShortfalls;
  _WorkingSetup? _working;
  int? _wentBackTo;
  bool? _heldSaved;
  Future<void> _savingHeld = Future.value();
  Timer? _sessionGoesOn;
  var _lastPushDuration = Duration.zero;
  var _pendingForceApply = false;
  var _authorizing = false;

  @override
  void build() {
    ref.onDispose(_stopRuntimeTicker);
    ref.onDispose(() => _sessionGoesOn?.cancel());
    ref.listen(appVisibleProvider, (_, _) => _syncRuntimeTicker());
    ref.listen(groupsProvider, (_, _) => _findAwaited());
    ref.listen(
      appSettingProvider.select((state) => state.showTrayTitle),
      (_, _) => _syncRuntimeTicker(),
    );
  }

  bool get _isTrafficShown =>
      ref.read(appVisibleProvider) ||
      (system.isMacOS &&
          !ref.read(safeModeProvider) &&
          ref.read(appSettingProvider).showTrayTitle);

  SetupParams get _setupParams => SetupParams(
    selectedMap: ref.read(selectedMapProvider),
    options: ref.read(coreOptionsProvider),
  );

  // The selection reaches the Core through changeProxy, not through an apply.
  SetupParams get _appliedParams =>
      _setupParams.copyWith(selectedMap: const {});

  Future<bool> fullSetup() async {
    if (!ref.read(initProvider)) return true;
    final wentBackTo = _wentBackTo;
    _wentBackTo = null;
    if (wentBackTo != null &&
        wentBackTo == ref.read(currentProfileIdProvider) &&
        _core.concordRunning) {
      return true;
    }
    ref.read(proxiesActionProvider.notifier).dropBufferedDelays();
    ref.read(delayDataSourceProvider.notifier).value = {};
    // A lost run has no Core to take the profile, so it comes back on it.
    final lost = _recovery.active && !_core.hostOwnsTun;
    if (lost) _recovery.reconnect();
    final setupResult = lost ? Future.value(true) : applyProfile(force: true);
    ref.read(logsProvider.notifier).value = FixedList(maxLogsLength);
    ref.read(requestsProvider.notifier).value = ConnectionLog(
      maxRequestsLength,
    );
    ref.read(dnsQueriesProvider.notifier).value = FixedList(
      maxDnsQueriesLength,
    );
    ref.read(dnsQueryCountProvider.notifier).value = 0;
    ref.read(requestCountProvider.notifier).value = 0;
    try {
      return await setupResult;
    } catch (e, s) {
      commonPrint.log('fullSetup ===> ${compactError(e)}, $s');
      return false;
    }
  }

  @protected
  bool get reportsServiceStart => system.isMobile;

  /// Android's VPN service moves a run onto new settings without a gap.
  @protected
  bool get restartsInPlace => system.isAndroid;

  void _setServiceStarting(bool starting) =>
      ref.read(serviceStartingProvider.notifier).value = starting;

  void _setLocalRunning(bool running) {
    _stopRuntimeTicker();
    if (!running) {
      _setServiceStarting(false);
      _startTime = null;
      debouncer.cancel(FunctionTag.applyProfile);
      _pendingForceApply = false;
      _updateRunTime();
      return;
    }

    _startTime ??= DateTime.now();
    if (_core.isConcord) _saveHeld(true);
    _updateRunTime();
    if (ref.read(siteRulesApplyingProvider) == SiteRulesPhase.stuck) {
      _letGoOfRules();
    }
    _syncRuntimeTicker();
    _recovery.onRunUp();
  }

  void _letGoOfRules() =>
      ref.read(siteRulesApplyingProvider.notifier).value = SiteRulesPhase.none;

  /// A later launch asks [preferences], as an app that is killed says nothing.
  Future<void> _saveHeld(bool held) {
    ref.read(runHeldProvider.notifier).value = held;
    if (_heldSaved == held) return _savingHeld;
    _heldSaved = held;
    return _savingHeld = _savingHeld.then((_) async {
      try {
        await preferences.saveRunHeld(held);
        await preferences.clearResumeAfterUpdate();
      } catch (error) {
        _heldSaved = null;
        commonPrint.log(
          'Saving whether the run is held failed: ${compactError(error)}',
          logLevel: LogLevel.warning,
        );
      }
    });
  }

  /// Only the user's own stop and an app about to end let a run go.
  Future<void> releaseRun() => _saveHeld(false);

  @protected
  Duration get sessionEndGrace => const Duration(minutes: 1);

  /// Windows asks before it ends a session, and another program may refuse. The
  /// run goes on till then, and is only marked again if the session does.
  Future<void> readyForSessionEnd() async {
    if (!_held) return;
    _heldSaved = null;
    _sessionGoesOn?.cancel();
    _sessionGoesOn = Timer(sessionEndGrace, () {
      if (_held) _saveHeld(true);
    });
    await _savingHeld;
    await preferences.saveRunHeld(false);
  }

  /// A held run that went without the user's stop is fetched back.
  void _onRunGone(String reason) {
    if (_core.concordRunning) return;
    if (!_held) {
      if (_core.concordStopped) _setLocalRunning(false);
      return;
    }
    _setLocalRunning(false);
    _clearTraffic();
    if (_recovery.active) return;
    _latestRunRequest = null;
    _recovery.onRunLost(reason);
  }

  void _syncRuntimeTicker() {
    if (_startTime == null || !_isTrafficShown) {
      _stopRuntimeTicker();
      return;
    }
    if (_runtimeTimer != null) {
      return;
    }
    _refreshRunningState();
    _runtimeTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _refreshRunningState(),
    );
  }

  void _stopRuntimeTicker() {
    _runtimeTimer?.cancel();
    _runtimeTimer = null;
  }

  // The runtime waits for its tick's traffic, so both redraw in one frame.
  void _refreshRunningState() {
    unawaited(
      ref
          .read(commonActionProvider.notifier)
          .updateTraffic()
          .whenComplete(_updateRunTime),
    );
  }

  void _updateRunTime() {
    final startTime = _startTime;
    final runTime = ref.read(runTimeProvider.notifier);
    if (startTime == null) {
      _runTimeMovedAt = null;
      runTime.value = null;
      return;
    }
    final now = DateTime.now();
    final movedAt = _runTimeMovedAt;
    // Starting sets it just before the first tick's read returns.
    if (movedAt != null && now.difference(movedAt) < _closestBeats) {
      return;
    }
    _runTimeMovedAt = now;
    runTime.value = _nextRunTime(runTime.value, now.difference(startTime));
  }

  @protected
  Future<DateTime?> serviceStartTime() async => service?.getRunTime();

  /// The tunnel's Core starts on the profile last saved for it, which pushing
  /// again only rebuilds; the app's Core missed whatever went to the tunnel. A
  /// tunnel connected from Settings joins the run.
  Future<void> adoptCore({required bool tunnel}) async {
    if (!tunnel) {
      await globalState.safeRun(() => applyProfile(force: true, silence: true));
      return;
    }
    if (!ref.read(isStartProvider)) {
      await setRunning(true);
    }
    globalState.lastConfigMd5 = await preferences.getAppliedConfigMd5();
    await globalState.safeRun(() => applyProfile(silence: true));
    await ref.read(proxiesActionProvider.notifier).updateGroups();
  }

  Future<void> initStatus() async {
    if (_initialRun == null) {
      await _restoreStatus();
    }
    Future<void>? joined;
    while (!identical(joined, _initialRun)) {
      joined = _initialRun;
      await joined;
    }
  }

  Future<void> _restoreStatus() async {
    final startTime = await serviceStartTime();
    final running = startTime?.isBeforeNow ?? false;
    final digest = running ? await preferences.getAppliedConfigMd5() : null;
    final resumeAfterUpdate = await preferences.hasResumeAfterUpdate();
    if (_initialRun != null) {
      return;
    }
    _startTime = startTime;
    if (running) {
      globalState.lastConfigMd5 = digest;
      await _run(true, initialize: true, resume: true);
    } else if (_core.isConcord &&
        (_held || resumeAfterUpdate || await _heldByLastVersion())) {
      await _saveHeld(true);
      await setRunning(true, initialize: true);
    } else if (resumeAfterUpdate && _core.guardsTraffic) {
      await _resumeAfterUpdate();
    } else if (ref.read(appSettingProvider).autoRun &&
        !ref.read(appSettingProvider).protectionPaused) {
      await setRunning(true, initialize: true);
    } else {
      await globalState.safeRun(() => applyProfile(force: true));
      if (system.isDesktop && _core.guardsTraffic) {
        await globalState.safeRun(releaseKillSwitch);
      }
      if (_core.isConcord) await releaseRun();
    }
  }

  /// Versions up to 5.2.0 did not save it, and a block one of them left may
  /// stand for a run it lost.
  Future<bool> _heldByLastVersion() async {
    if (!_core.guardsTraffic ||
        ref.read(appSettingProvider).protectionPaused ||
        await preferences.isRunHeld() != null) {
      return false;
    }
    try {
      final status = await _core.getGuardStatus();
      return status.state == GuardState.blocked && !status.strict;
    } catch (_) {
      return false;
    }
  }

  /// A Core that died while connected left the machine blocked.
  @protected
  Future<void> releaseKillSwitch() => _core.stopListener();

  /// Owed until a run guards, since only a privileged Core lifts the block.
  Future<void> _resumeAfterUpdate() async {
    await setRunning(true, initialize: true);
    await globalState.safeRun(() async {
      if (await guardState() == GuardState.protected) {
        await preferences.clearResumeAfterUpdate();
      }
    });
  }

  @protected
  Future<GuardState> guardState() async => (await _core.getGuardStatus()).state;

  bool get wantsRunning =>
      ref.read(isStartProvider) ||
      _resumeOnRestart ||
      _held ||
      _recovery.active;

  /// The lost session gets no stop; work begun for the old run stops counting.
  void onCoreLost() {
    if (_startTime == null) {
      return;
    }
    _resumeOnRestart = true;
    _latestRunRequest = null;
    _setLocalRunning(false);
    ref.read(runningVpnOptionsProvider.notifier).value = null;
    if (_core.isConcord) {
      _recovery.onRunLost(ref.read(coreStopReasonProvider) ?? '');
    }
  }

  void resumeOnRestart() {
    _resumeOnRestart = true;
  }

  void _dropRunRequest() {
    _latestRunRequest = null;
    _resumeOnRestart = false;
    ref.read(runStartingProvider.notifier).value = false;
  }

  /// Connecting is what ends a pause.
  Future<void> resumeProtection() async {
    if (!ref.read(appSettingProvider).protectionPaused) return;
    ref
        .read(appSettingProvider.notifier)
        .update((state) => state.copyWith(protectionPaused: false));
    await syncProtectionPaused();
  }

  @protected
  Future<void> syncProtectionPaused() =>
      ref.read(coreActionProvider.notifier).syncProtectionPaused();

  Future<bool> setRunning(bool running, {bool initialize = false}) {
    if (running && !initialize && !ref.read(initProvider)) {
      return Future.value(true);
    }
    return _run(running, initialize: running && initialize);
  }

  Future<bool> _run(
    bool running, {
    required bool initialize,
    bool resume = false,
  }) {
    if (!running) {
      _recovery.cancel();
      _letGoOfRules();
      if (_core.isConcord) unawaited(releaseRun());
    }
    final request = _RunRequest(
      running: running,
      initialize: initialize,
      resume: resume,
      previousStartTime: _startTime,
    );
    _latestRunRequest = request;
    _resumeOnRestart = false;
    if (running && _startTime == null && reportsServiceStart) {
      _setServiceStarting(true);
    }
    if (!running || !_core.isConcord) _setLocalRunning(running);
    final starting = ref.read(runStartingProvider.notifier)..value = running;
    final task = (running ? _start(request) : _stop(request)).whenComplete(() {
      if (ref.mounted && _isCurrent(request)) starting.value = false;
    });
    if (initialize || _initialRun != null && !ref.read(initProvider)) {
      // The caller reports the outcome. Bootstrap waits for the transition to settle.
      _initialRun = task.then<void>((_) {}, onError: (Object _) {});
    }
    return task;
  }

  Future<bool> _start(_RunRequest request) async {
    if (_core.guardsTraffic && ref.read(appSettingProvider).protectionPaused) {
      await resumeProtection();
    }
    if (request.initialize || _core.isConcord) {
      var applied = false;
      var failure = '';
      int? picked;
      do {
        picked = ref.read(currentProfileIdProvider);
        try {
          applied = await applyProfile(
            force: !request.resume,
            preloadInvoke: () => _startCoreRunning(request),
          );
        } catch (error) {
          failure = userFacingErrorMessage(error, currentAppLocalizations);
        }
        // One picked meanwhile is the one to come up.
      } while (_core.isConcord &&
          !applied &&
          _isCurrent(request) &&
          picked != ref.read(currentProfileIdProvider));
      if (!applied && _isCurrent(request)) {
        if (failure.isNotEmpty && !_core.concordRunning) _tellRunError(failure);
        await globalState.safeRun(
          _core.isConcord ? () => _failConcordStart(failure) : _failStart,
          onError: _onSetupError,
        );
      }
      if (applied &&
          _core.isConcord &&
          _isCurrent(request) &&
          _core.concordRunning) {
        _setLocalRunning(true);
      }
      return applied;
    }

    try {
      await _startCoreRunning(request);
    } catch (_) {
      _rollbackRunning(request);
      rethrow;
    }
    final applied = await inputsApplied();
    if (_isCurrent(request) && !applied) {
      applyProfileDebounce(force: true, silence: true);
    }
    return true;
  }

  Future<void> _failStart() async {
    if (!_phoneRun.isUp) await setRunning(false);
  }

  /// Only the user's own stop opens a block, so a start that fails behind one
  /// stays on for its button to stop, and one that brings a held run back is
  /// tried again.
  Future<void> _failConcordStart(String reason) async {
    if (_core.concordRunning) {
      _setLocalRunning(true);
      return;
    }
    try {
      await _core.failConcordRun();
    } finally {
      if (_held) {
        _onRunGone(reason);
      } else {
        _setLocalRunning(!_core.concordStopped && !_recovery.active);
        _clearTraffic();
      }
    }
  }

  void _clearTraffic() {
    resetCoreTraffic();
    ref.read(trafficsProvider.notifier).clear();
    ref.read(totalTrafficProvider.notifier).value = const Traffic();
    ref.read(nodeSpeedsProvider.notifier).value = const {};
  }

  Future<void> _startCoreRunning(_RunRequest request) async {
    try {
      await _setCoreRunning(request);
    } catch (error) {
      if (_isCurrent(request) || !_isUnanswered(error)) {
        rethrow;
      }
    }
  }

  Future<bool> _stop(_RunRequest request) async {
    (Object, StackTrace)? unanswered;
    try {
      await _setCoreRunning(request);
    } catch (error, stackTrace) {
      if (!_isUnanswered(error)) {
        _rollbackRunning(request);
        rethrow;
      }
      unanswered = (error, stackTrace);
    }
    await _savingHeld;
    if (!_isCurrent(request)) {
      return true;
    }
    _clearTraffic();
    // A silent Core is gone or hung; running again would proxy traffic to it.
    if (unanswered case (final error, final stackTrace)) {
      Error.throwWithStackTrace(error, stackTrace);
    }
    return true;
  }

  Future<void> _setCoreRunning(_RunRequest request) {
    return _listenerScheduler.run(() async {
      if (!_isCurrent(request)) return;
      if (ref.read(safeModeProvider) && !_core.isConcord) {
        _setServiceStarting(false);
        return;
      }
      await _setListening(request.running);
    });
  }

  Future<void> _setListening(bool running) async {
    if (_core.isConcord) {
      if (!running) await ref.read(usageRecorderProvider.notifier).finish();
      await setCoreRunning(running);
      if (running && !_core.concordRunning) {
        throw const CoreMethodException(
          code: coreServiceFaultCode,
          message: 'The Core did not start running',
        );
      }
      return;
    }
    final vpnOptions = _phoneRun.runnable(
      await ref.read(vpnOptionsProvider.future),
    );
    if (running) _phoneRun.onSent(vpnOptions);
    try {
      await setCoreRunning(running);
    } catch (error) {
      if (_isUnanswered(error)) {
        ref.read(runningVpnOptionsProvider.notifier).value = null;
      }
      rethrow;
    }
    ref.read(runningVpnOptionsProvider.notifier).value = running
        ? vpnOptions
        : null;
  }

  bool _isUnanswered(Object error) =>
      isUnansweredCoreError(error) ||
      error is CoreMethodException && error.code == 'service_refused';

  void _tellRunError(String message) {
    if (_onSetupError case final report?) {
      report(message);
    } else {
      dialogs.showBanner(message, level: BannerLevel.error);
    }
  }

  Future<void> restartVpn() async {
    if (!ref.read(isStartProvider)) {
      return;
    }
    if (_core.hostOwnsTun) return _phoneRun.applySettings();
    await setRunning(false);
    await setRunning(true);
  }

  void _rollbackRunning(_RunRequest request) {
    if (!_isCurrent(request)) {
      return;
    }
    if (_core.concordStopped) {
      _setLocalRunning(false);
      return;
    }
    _startTime = request.previousStartTime;
    _setLocalRunning(!request.running);
  }

  bool _isCurrent(_RunRequest request) => identical(_latestRunRequest, request);

  /// A stop that failed leaves the run up, and one that was lost no request.
  bool get _stopped =>
      _latestRunRequest?.running == false && !ref.read(isStartProvider);

  bool get _isRestarting => ref.read(coreActionProvider.notifier).restarting;

  Future<void> updateConfigDebounce() async {
    debouncer.call(FunctionTag.updateConfig, updateConfig);
  }

  @protected
  Future<void> setCoreRunning(bool running) {
    return running ? _core.startListener() : _core.stopListener();
  }

  @protected
  void resetCoreTraffic() {
    _core.resetTraffic();
  }

  @visibleForTesting
  Future<void> updateConfig() async {
    await globalState.safeRun(() async {
      final patchConfig = ref.read(patchClashConfigProvider);
      final network = ref.read(networkSettingProvider);
      final shouldContinueSetup = await requestAdmin(needsTun(patchConfig));
      if (!shouldContinueSetup) {
        await _restartCoreAfterAuthorization();
        return;
      }
      final params = _hostUpdateParams(patchConfig);
      if (system.isIOS) {
        await service?.syncUpdateParams(params);
      }
      try {
        await _core.updateConfig(params);
        _working = (
          profileId: _working?.profileId,
          patch: patchConfig,
          network: network,
        );
      } catch (error) {
        if (!_core.isConcord) rethrow;
        final reason = userFacingErrorMessage(error, currentAppLocalizations);
        if (_core.concordRunning) {
          _takeBackSettings(patchConfig, network);
          dialogs.showBanner(
            currentAppLocalizations.settingNotChanged(reason),
            level: BannerLevel.error,
          );
          return;
        }
        _onRunGone(reason);
        rethrow;
      }
    });
  }

  /// Puts back what a run was refused, unless the user has moved on from it. A
  /// system proxy turned off stays off.
  bool _takeBackSettings(PatchClashConfig patch, NetworkProps network) {
    final working = _working;
    if (working == null) return false;
    final taken = network.copyWith(
      systemProxy: network.systemProxy && working.network.systemProxy,
      localPort: working.network.localPort,
      bypassPrivateRoute: working.network.bypassPrivateRoute,
      appendSystemDns: working.network.appendSystemDns,
      authentication: working.network.authentication,
    );
    if (patch == working.patch && network == taken) return false;
    if (ref.read(patchClashConfigProvider) == patch) {
      ref.read(patchClashConfigProvider.notifier).value = working.patch;
    }
    if (ref.read(networkSettingProvider) == network) {
      ref.read(networkSettingProvider.notifier).value = taken;
    }
    return true;
  }

  /// The run goes on as it was, so what it was refused goes back to that.
  void _keepRun(
    int? profileId,
    String reason, {
    required PatchClashConfig patch,
    required NetworkProps network,
    required bool putBack,
  }) {
    final l = currentAppLocalizations;
    final working = _working;
    final switched = working != null && working.profileId != profileId;
    if (!switched && !putBack && _takeBackSettings(patch, network)) {
      dialogs.showBanner(l.settingNotChanged(reason), level: BannerLevel.error);
      return;
    }
    _noteProfile(profileId, reason);
    final previous = working?.profileId;
    final gone =
        switched &&
        !ref.read(profilesProvider).any((profile) => profile.id == previous);
    if (switched && !gone && ref.read(currentProfileIdProvider) == profileId) {
      _wentBackTo = previous;
      ref.read(currentProfileIdProvider.notifier).value = previous;
    }
    dialogs.showBanner(
      gone ? l.restoreNotApplied(reason) : l.profileNotApplied(reason),
      level: BannerLevel.error,
      onTap: switched && !gone
          ? () => ref.read(currentProfileIdProvider.notifier).value = profileId
          : null,
    );
  }

  /// Moves a run to [id], and answers whether it took.
  Future<bool> switchProfile(int id) async {
    ref.read(currentProfileIdProvider.notifier).value = id;
    if (!_core.concordRunning) return true;
    await applyProfile(force: true);
    return ref.read(currentProfileIdProvider) == id && _core.concordRunning;
  }

  void _noteProfile(int? profileId, [String? reason]) {
    if (profileId == null) return;
    ref
        .read(profileRefusalsProvider.notifier)
        .update(
          (refusals) => {
            for (final MapEntry(:key, :value) in refusals.entries)
              if (key != profileId) key: value,
            profileId: ?reason,
          },
        );
  }

  /// Puts the text before its newest back into each profile whose newest the
  /// Core [refused], or settles on the newest. Answers whether one went back.
  Future<bool> _settleProfiles(
    Iterable<int> profileIds, {
    required bool refused,
  }) async {
    var putBack = false;
    for (final id in profileIds) {
      try {
        if (refused) {
          putBack = await ProfileExtension.restorePrevious(id) || putBack;
        } else {
          await ProfileExtension.dropPrevious(id);
        }
      } on FileSystemException catch (error) {
        commonPrint.log(
          'Settling profile $id failed: ${compactError(error)}',
          logLevel: LogLevel.warning,
        );
      }
    }
    return putBack;
  }

  /// A custom profile runs the nodes of the ones it names as well.
  static Set<int> _profilesIn(int? profileId, SetupState? state) => {
    ?profileId,
    for (final group in state?.proxyGroups ?? const <ProxyGroup>[])
      for (final name in group.use ?? const <String>[])
        ?state!.profileProviders[name],
  };

  UpdateParams _hostUpdateParams(PatchClashConfig patchConfig) =>
      _effectivePatchConfig(patchConfig).toUpdateParams(
        authentication: ref
            .read(networkSettingProvider)
            .authentication
            .credentials,
        options: ref.read(coreOptionsProvider),
      );

  @protected
  Duration get minApplyDebounce => const Duration(seconds: 2);

  /// A push held up by a rule-set download or a Core timeout says little
  /// about the load, yet would hold back every apply after it.
  @protected
  Duration get maxApplyDebounce => const Duration(seconds: 10);

  void applyProfileDebounce({bool silence = false, bool force = false}) {
    _pendingForceApply |= force;
    debouncer.call(
      FunctionTag.applyProfile,
      (silence) {
        final force = _pendingForceApply;
        _pendingForceApply = false;
        applyProfile(silence: silence, force: force);
      },
      args: [silence],
      duration: Duration(
        microseconds: _lastPushDuration.inMicroseconds.clamp(
          minApplyDebounce.inMicroseconds,
          maxApplyDebounce.inMicroseconds,
        ),
      ),
    );
  }

  void changeMode(Mode mode) {
    ref
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: mode));
    if (mode == Mode.global) {
      ref
          .read(proxiesActionProvider.notifier)
          .updateCurrentGroupName(GroupName.GLOBAL.name);
    }
  }

  /// For leaving an editor: a profile whose inputs match the config the Core
  /// already runs is not rebuilt, which on a large profile takes a while.
  void autoApplyProfile() {
    runAfterFrame(() async {
      if (!await inputsApplied()) {
        await applyProfile();
      }
    });
  }

  /// Whether the Core runs what the current profile and settings make now.
  Future<bool> inputsApplied() async {
    final applied = _appliedInputs;
    if (applied == null) {
      return false;
    }
    final profileId = ref.read(currentProfileIdProvider);
    final SetupState setupState;
    try {
      setupState = await ref.read(setupStateProvider(profileId).future);
    } catch (_) {
      return false;
    }
    return applied ==
        (
          setupState,
          _effectivePatchConfig(ref.read(patchClashConfigProvider)),
          ref.read(networkSettingProvider),
          _appliedParams,
          ref.read(siteRuleListProvider).rules,
        );
  }

  // False means building the profile, the config write, or the Core setup
  // step failed; a profile that fails to build is still pushed to the Core
  // as the empty config so it never keeps serving the previous one.
  // authorizeCore failures still throw.
  Future<bool> applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
  }) => _applyProfile(
    force: force,
    silence: silence,
    preloadInvoke: preloadInvoke,
  );

  Future<bool> _applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
    void Function(String message)? onError,
  }) async {
    final result = await _runSetup(
      force: force,
      silence: silence,
      preloadInvoke: preloadInvoke,
      onError: onError,
    );
    final applied = result != _SetupTaskResult.failed;
    // Applying brings back a run held behind its block, even a lost one.
    if (applied && ref.mounted && _recovery.active && !_recovery.reconnecting) {
      if (_core.concordRunning) {
        _recovery.cancel();
        _setLocalRunning(true);
      } else if (_held) {
        _recovery.reconnect();
      }
    }
    return applied;
  }

  Future<bool> tryProfile() async {
    void note(String message) => commonPrint.log(
      'trying the profile failed: $message',
      logLevel: LogLevel.warning,
    );
    try {
      return await _applyProfile(silence: true, onError: note);
    } catch (error) {
      note(compactError(error));
      return false;
    }
  }

  /// Tells by an error what the Core would refuse of the profile and settings
  /// as they are now, which a run goes on without.
  Future<void> checkProfile() async {
    if (!_core.isConcord) return;
    final profileId = ref.read(currentProfileIdProvider);
    final built = await getProfile(
      setupState: await ref.read(setupStateProvider(profileId).future),
      patchConfig: ref.read(patchClashConfigProvider),
    );
    if (built.base case final base?) {
      await _core.checkSetup(_setupParams.copyWith(base: base));
    }
  }

  Future<_SetupTaskResult> _runSetup({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
    void Function(String message)? onError,
  }) async {
    final result = await _setupScheduler.run(() {
      return _setupConfig(
        force: force,
        silence: silence,
        preloadInvoke: preloadInvoke,
        onError: onError,
        onUpdated: () async {
          await ref.read(proxiesActionProvider.notifier).updateGroups();
          _findAwaited();
          await ref.read(providersProvider.notifier).syncProviders();
        },
      );
    });
    if (result != _SetupTaskResult.handoffToCoreRestart) {
      return result;
    }
    // Concord shows a run only once it is up, so the restart is told of one.
    if (preloadInvoke != null && !_stopped) resumeOnRestart();
    // Release the current serial task before restartCore reapplies the profile.
    final restarted = await _restartCoreAfterAuthorization();
    return restarted ? _SetupTaskResult.completed : _SetupTaskResult.failed;
  }

  Future<bool> _restartCoreAfterAuthorization() async {
    try {
      return await ref
          .read(coreActionProvider.notifier)
          .restartCore(relaunch: true);
    } catch (_) {
      _forgetTunAuthorization();
      rethrow;
    }
  }

  /// A restart asks first, as [_setupConfig] would before handing off to it:
  /// the apply inside the restart must not hand off to the restart it runs in.
  /// Returns whether it was granted now.
  Future<bool> _authorizeTunBeforeRestart() async {
    bool authorized() =>
        ref.read(authorizedTunEnableProvider) ==
        TunAuthorizationState.authorized;
    if (authorized() && !await coreStillAuthorized() && authorized()) {
      _forgetTunAuthorization();
    }
    return !await requestAdmin(needsTun(ref.read(patchClashConfigProvider)));
  }

  Future<bool> _restartsUnasked() async =>
      switch (ref.read(authorizedTunEnableProvider)) {
        TunAuthorizationState.none =>
          ref.read(safeModeProvider) ||
              !needsTun(ref.read(patchClashConfigProvider)),
        TunAuthorizationState.authorized => await coreStillAuthorized(),
        _ => true,
      };

  /// Another build can replace the macOS copy or a Concord Helper, which the
  /// launch then skips.
  @protected
  Future<bool> coreStillAuthorized() async =>
      !(system.isMacOS || system.hasConcordHelper) ||
      await system.checkIsAdmin();

  void _forgetTunAuthorization() {
    ref.read(authorizedTunEnableProvider.notifier).value =
        TunAuthorizationState.none;
  }

  /// With a base, [BuiltProfile.yaml] is only the overlay the Core applies.
  Future<BuiltProfile> getProfile({
    required SetupState setupState,
    required PatchClashConfig patchConfig,
  }) async {
    final profileId = setupState.profileId;
    if (profileId == null) {
      final yaml = await encodeYamlTask({
        ...inboundConfigOf(
          _core.isConcord ? _effectivePatchConfig(patchConfig) : patchConfig,
          authentication: ref
              .read(networkSettingProvider)
              .authentication
              .credentials,
        ),
        if (_core.isConcord) ...{
          ..._hostUpdateParams(
            patchConfig,
          ).concordSettings(savedProfile: false),
          'rules': const ['MATCH,REJECT'],
        },
      });
      return (
        yaml: yaml,
        md5: yaml.toMd5(),
        counts: configCountsOf(const {}),
        base: null,
        sites: null,
      );
    }
    if (_core.isConcord) {
      return _buildConcordProfile(
        profileId,
        setupState,
        _withheld(profileId, setupState, _effectivePatchConfig(patchConfig)),
      );
    }
    final defaultUA = globalState.packageInfo.ua;
    final networkSetting = ref.read(
      networkSettingProvider.select(
        (state) => (
          appendSystemDns: state.appendSystemDns,
          bypassPrivateRoute: state.bypassPrivateRoute,
          authentication: state.authentication,
        ),
      ),
    );
    final appendSystemDns = networkSetting.appendSystemDns;
    final isCustom = setupState.profileType == ProfileType.custom;
    final profileBase = isCustom ? null : await _core.getProfileBase(profileId);
    final rawConfig = profileBase?.base.config ?? _customProxies(setupState);
    final sites = await _planSites(
      profileId,
      setupState,
      base: profileBase?.base,
    );
    final proxyGroups = isCustom ? setupState.proxyGroups : <ProxyGroup>[];
    final rules = isCustom ? setupState.rules : <Rule>[];
    final directory = await appPath.profilesPath;
    final injected = await _resolveInjectedProviders(
      setupState,
      proxyGroups: proxyGroups,
      rules: rules,
    );
    final res = await makeRealProfileTask(
      MakeRealProfileState(
        rules: rules,
        proxyGroups: proxyGroups,
        injectedProxyProviders: injected.proxies,
        injectedRuleProviders: injected.rules,
        profilesPath: directory,
        profileId: profileId,
        rawConfig: rawConfig,
        realPatchConfig: patchConfig,
        overrides: setupState.overrides,
        bypassPrivateRoute: networkSetting.bypassPrivateRoute,
        appendSystemDns: appendSystemDns,
        // sing-tun points the system resolver at the TUN by default with
        // auto-route everywhere but macOS, where native does it through a
        // dynamic store entry that configd drops when the Core exits.
        defaultTunDnsMode: system.isMacOS ? 'native' : null,
        defaultUA: defaultUA,
        authentication: networkSetting.authentication.credentials,
        siteComment: sites.plan.toComment(),
      ),
    );
    if (profileBase == null) {
      return (
        yaml: res.yaml,
        md5: res.md5,
        counts: (
          groups: res.counts.groups,
          proxies: res.counts.proxies,
          rules: res.counts.rules + sites.plan.length,
        ),
        base: null,
        sites: sites,
      );
    }
    final (:base, :path) = profileBase;
    return (
      yaml: res.yaml,
      md5: '${res.md5}${base.digest}'.toMd5(),
      counts: (
        groups: res.counts.groups + base.proxyGroups,
        proxies: res.counts.proxies + base.proxies,
        rules: res.counts.rules + base.rules + sites.plan.length,
      ),
      base: SetupBase(path: path, overlay: res.yaml),
      sites: sites,
    );
  }

  Map<String, dynamic> _customProxies(SetupState state) => {
    'proxies': appProxiesPayload(
      state.appProxies,
      dialers: state.proxyDialers,
      groups: state.proxyGroups,
    ),
  };

  /// Without the tunnel a profile goes by its own rules, which may leave
  /// directly where the script it had said otherwise. Until somebody lets it,
  /// one goes by Home.
  PatchClashConfig _withheld(
    int profileId,
    SetupState state,
    PatchClashConfig patchConfig,
  ) {
    if (patchConfig.tun.enable || state.profileType == ProfileType.custom) {
      return patchConfig;
    }
    final script = ref
        .read(siteRuleListProvider)
        .rules
        .scripts
        .firstWhereOrNull((script) => script.profile == profileId);
    final isHeld = script == null
        ? ref.read(profileProvider(profileId))?.scriptId != null
        : !script.released;
    return isHeld ? patchConfig.copyWith(mode: Mode.global) : patchConfig;
  }

  /// A profile filled in by hand has no [base], and is told whole.
  Future<_PlannedSites> _planSites(
    int profileId,
    SetupState state, {
    required ProfileBase? base,
  }) async {
    final rules = ref.read(siteRuleListProvider).rules;
    final isCustom = state.profileType == ProfileType.custom;
    final outbounds = !needsSiteOutbounds(rules, profileId, isCustom: isCustom)
        ? const SiteOutbounds()
        : base == null
        ? SiteOutbounds.fromJson(
            profileOutboundsOf({
              ..._customProxies(state),
              'proxy-groups': [
                for (final group in state.proxyGroups) group.definition,
              ],
            }),
            nested: state.proxyGroups.any(
              (group) => group.use?.isNotEmpty ?? false,
            ),
            matchTarget: matchTargetOf(state.rules.reversed),
          )
        : await _outboundsOf(profileId, base);
    return (
      rules: rules,
      plan: planSiteRules(
        rules,
        profileId: profileId,
        outbounds: outbounds,
        isMobile: !_core.isConcord,
        isCustom: isCustom,
        listed: siteRuleListsOf(base?.config ?? const {}),
        picks: ref.read(profileProvider(profileId))?.selectedMap ?? const {},
      ),
    );
  }

  Future<SiteOutbounds> _outboundsOf(int profileId, ProfileBase base) async {
    if (_outbounds case (
      :final digest,
      :final outbounds,
    ) when digest == base.digest) {
      return outbounds;
    }
    final outbounds = SiteOutbounds.fromJson(
      await _core.getProfileOutbounds(profileId),
      nested: switch (base.config['proxy-providers']) {
        final Map<Object?, Object?> providers => providers.isNotEmpty,
        _ => false,
      },
      matchTarget: firstMatchTarget(base.matchRules),
    );
    _outbounds = (digest: base.digest, outbounds: outbounds);
    return outbounds;
  }

  /// Tells what became of the rules, and answers those the config now goes by:
  /// what was found out about the servers in them is kept along.
  SiteRules _takeSites(_PlannedSites? sites) {
    final rules = ref.read(siteRuleListProvider).rules;
    ref
        .read(siteRuleStatesProvider.notifier)
        .take(sites?.plan ?? const SitePlan());
    return sites == null || identical(rules, sites.rules)
        ? ref.read(siteRuleListProvider).rules
        : sites.rules;
  }

  Future<BuiltProfile> _buildConcordProfile(
    int profileId,
    SetupState state,
    PatchClashConfig patchConfig,
  ) async {
    final custom = state.profileType == ProfileType.custom;
    final saved = custom ? null : await _core.getProfileBase(profileId);
    final sites = await _planSites(profileId, state, base: saved?.base);
    final overlay = saved == null
        ? <String, dynamic>{
            ..._customProxies(state),
            'proxy-groups': state.proxyGroups
                .map((group) => group.definition)
                .toList(),
            'rules': state.rules.map((rule) => rule.rawValue).toList(),
          }
        : <String, dynamic>{
            for (final MapEntry(:key, :value) in saved.base.config.entries)
              if (value != null && key != 'rules') key: value,
          };
    for (final key in const [
      'tunnels',
      'ss-config',
      'vmess-config',
      'tuic-server',
      'iptables',
    ]) {
      if (overlay[key] case final value?
          when value != '' &&
              !(value is Iterable && value.isEmpty) &&
              !(value is Map && value.isEmpty)) {
        throw CoreMethodException(
          code: 'unsupported_profile',
          message: 'Concord desktop does not activate $key from a profile',
        );
      }
    }
    final authentication = ref
        .read(networkSettingProvider)
        .authentication
        .credentials;
    overlay.addAll({
      ...inboundConfigOf(patchConfig, authentication: authentication),
      ..._hostUpdateParams(patchConfig).concordSettings(savedProfile: true),
      'external-controller-tls': '',
      'external-controller-unix': '',
      'external-controller-pipe': '',
      'external-ui': '',
      'external-ui-url': '',
    });
    for (final (key, overrides) in [
      (
        'dns',
        state.overrides.dns.overrideJson(state.overrides.dnsOverrideKeys),
      ),
      (
        'ntp',
        state.overrides.ntp.overrideJson(state.overrides.ntpOverrideKeys),
      ),
      (
        'sniffer',
        state.overrides.sniffer.overrideJson(
          state.overrides.snifferOverrideKeys,
        ),
      ),
    ]) {
      if (overrides.isNotEmpty) {
        overlay[key] = {
          if (overlay[key] case final Map original) ...original,
          ...overrides,
        };
      }
    }
    if (overlay['listeners'] case final List listeners) {
      overlay['listeners'] = [
        for (final listener in listeners)
          if (listener is Map)
            {
              ...listener,
              'listen': '127.0.0.1',
              // The Core asks for these only on the port of the profile itself.
              if (authentication.isNotEmpty &&
                  !concordListenerHasLogins(listener))
                'authentication': authentication,
            }
          else
            listener,
      ];
    }
    if (overlay['dns'] case final Map dns) {
      if (dns['listen'] case final String listen when listen.isNotEmpty) {
        final port = int.tryParse(listen.split(':').last);
        if (port == null || port < 1 || port > 65535) {
          throw const CoreMethodException(
            code: 'invalid_profile',
            message: 'Concord profile DNS listener needs a valid port',
          );
        }
        overlay['dns'] = {...dns, 'listen': '127.0.0.1:$port'};
      }
    }
    final injected = await _resolveInjectedProviders(
      state,
      proxyGroups: custom ? state.proxyGroups : const [],
      rules: state.rules,
    );
    for (final (section, providers) in [
      ('proxy-providers', injected.proxies),
      ('rule-providers', injected.rules),
    ]) {
      if (providers.isNotEmpty) {
        overlay[section] = {
          if (overlay[section] case final Map existing) ...existing,
          ...providers,
        };
      }
    }
    for (final (section, folder) in [
      ('proxy-providers', proxiesProviderDirectoryName),
      ('rule-providers', rulesProviderDirectoryName),
    ]) {
      if (overlay[section] case final Map providers) {
        final confined = <String, dynamic>{};
        final home = await appPath.homeDirPath;
        final directory = await appPath.getProviderDirPath(profileId, folder);
        for (final MapEntry(:key, :value) in providers.entries) {
          if (value is! Map) {
            confined[key as String] = value;
            continue;
          }
          final provider = Map<String, dynamic>.from(value);
          if (provider['type'] == 'http') {
            provider['path'] = join(
              directory,
              '$key@${provider['url']}'.toMd5(),
            );
          } else if ((provider['type'], provider['path']) case (
            'file',
            final String path,
          )) {
            final local = normalize(join(home, path));
            if (!isWithin(home, local) ||
                !isWithin(
                  await Directory(home).resolveSymbolicLinks(),
                  await File(local).resolveSymbolicLinks(),
                )) {
              throw CoreMethodException(
                code: 'unsupported_profile',
                message:
                    '$section.$key must use a file inside the Concord data directory',
              );
            }
            provider['path'] = local;
          }
          confined[key as String] = provider;
        }
        overlay[section] = confined;
      }
    }
    final yaml = await encodeYamlTask(overlay);
    final plan = sites.plan.isEmpty ? null : sites.plan.toJson();
    final counts = saved == null
        ? configCountsOf(overlay)
        : (
            groups: saved.base.proxyGroups,
            proxies: saved.base.proxies,
            rules: saved.base.rules,
          );
    return (
      yaml: yaml,
      md5:
          '$profileId:${yaml.toMd5()}:${saved?.base.digest ?? ''}'
                  '${plan == null ? '' : ':${jsonEncode(plan)}'}'
              .toMd5(),
      counts: (
        groups: counts.groups,
        proxies: counts.proxies,
        rules: counts.rules + sites.plan.length,
      ),
      base: SetupBase(
        path: saved?.path ?? await appPath.getProfilePath(profileId.toString()),
        overlay: yaml,
        generated: custom ? true : null,
        sites: plan,
      ),
      sites: sites,
    );
  }

  /// The servers of a subscription within the profile are known only once the
  /// Core has loaded it, and the rules for them go by Home until then.
  void _findAwaited() {
    final profileId = ref.read(currentProfileIdProvider);
    final states = ref.read(siteRuleStatesProvider);
    if (profileId == null ||
        _appliedInputs?.$1.profileId != profileId ||
        !states.values.any((state) => state.waiting)) {
      return;
    }
    final servers = {
      for (final group in ref.read(groupsProvider))
        for (final proxy in group.all)
          if (!isConcordServerlessType(proxy.type)) proxy.name,
    };
    final found = <int, SiteTarget>{};
    for (final rule in ref.read(siteRuleListProvider).rules.rules) {
      final target = rule.target;
      final name = [
        target?.name,
        target?.or,
      ].firstWhereOrNull(servers.contains);
      if (name != null && (states[rule.id]?.waiting ?? false)) {
        found[rule.id] = SiteTarget(name, or: target!.or, profile: profileId);
      }
    }
    if (found.isNotEmpty) {
      ref.read(siteRuleListProvider.notifier).learn(found);
      applyProfileDebounce(silence: true);
    }
  }

  /// Only what the custom profile actually references is injected, so an
  /// app-level provider costs nothing in the profiles that never name it.
  Future<({Map<String, dynamic> proxies, Map<String, dynamic> rules})>
  _resolveInjectedProviders(
    SetupState setupState, {
    required List<ProxyGroup> proxyGroups,
    required List<Rule> rules,
  }) async {
    final usedProxyProviders = <String>{
      for (final proxyGroup in proxyGroups) ...?proxyGroup.use,
    };
    final usedRuleProviders = <String>{
      for (final rule in rules) ...rule.ruleSets,
      if (setupState.profileType == ProfileType.custom)
        ...setupState.overrides.ruleSets,
    };
    if (usedProxyProviders.isEmpty && usedRuleProviders.isEmpty) {
      return (
        proxies: const <String, dynamic>{},
        rules: const <String, dynamic>{},
      );
    }
    final options = setupState.overrides.proxyProviders;
    final proxies = <String, dynamic>{};
    for (final entry in setupState.profileProviders.entries) {
      if (!usedProxyProviders.contains(entry.key)) {
        continue;
      }
      proxies[entry.key] = {
        'type': 'file',
        'path': await appPath.getProfilePath(entry.value.toString()),
        ...?options[entry.key]?.definition,
      };
    }
    final clashProvidersAction = ref.read(
      clashProvidersActionProvider.notifier,
    );
    final ruleProviders = <String, dynamic>{};
    for (final provider in setupState.clashProviders) {
      if (!usedRuleProviders.contains(provider.label)) {
        continue;
      }
      final prepared = await clashProvidersAction.prepare(provider);
      ruleProviders[prepared.label] = prepared.definition(
        await prepared.corePath,
      );
    }
    return (proxies: proxies, rules: ruleProviders);
  }

  Future<String> getProfileWithId(int profileId) async {
    try {
      final setupState = await ref.read(setupStateProvider(profileId).future);
      final patchClashConfig = ref.read(patchClashConfigProvider);
      final res = await getProfile(
        setupState: setupState,
        patchConfig: patchClashConfig,
      );
      return switch (res.base) {
        final base? => await _core.buildProfile(base),
        null => withoutSiteComment(res.yaml),
      };
    } catch (e) {
      dialogs.showBanner(e.toString(), level: BannerLevel.error);
    }
    return '';
  }

  PatchClashConfig _effectivePatchConfig(PatchClashConfig patchConfig) {
    final authorized =
        ref.read(authorizedTunEnableProvider) ==
        TunAuthorizationState.authorized;
    if (_core.isConcord) {
      final tunnels = coreForcesTun && authorized;
      return patchConfig.copyWith(
        tun: patchConfig.tun.copyWith(enable: tunnels),
        // Without the tunnel, the port is the only way in.
        mixedPort: tunnels && ref.read(localPortClosedProvider)
            ? 0
            : patchConfig.mixedPort,
        allowLan: false,
        port: 0,
        socksPort: 0,
        redirPort: 0,
        tproxyPort: 0,
      );
    }
    if (ref.read(safeModeProvider)) {
      return patchConfig.copyWith(tun: patchConfig.tun.copyWith(enable: false));
    }
    final tunnels = needsTun(patchConfig) && authorized;
    return patchConfig.copyWith(
      tun: patchConfig.tun.copyWith(enable: tunnels),
      mixedPort: tunnels && ref.read(localPortClosedProvider)
          ? 0
          : patchConfig.mixedPort,
    );
  }

  @protected
  Future<AuthorizeCode> authorizeCore() {
    return system.authorizeCore(
      prompt: currentAppLocalizations.coreAuthorizePrompt,
    );
  }

  /// The desktop Core opens TUN whatever the setting says (`core/lockdown.go`).
  @protected
  bool get coreForcesTun => system.isDesktop && _core.guardsTraffic;

  @visibleForTesting
  bool needsTun(PatchClashConfig patchConfig) =>
      coreForcesTun || !_core.isConcord && patchConfig.tun.enable;

  Future<void> reauthorizeCore() async {
    if (!_core.guardsTraffic || ref.read(safeModeProvider) || _authorizing) {
      return;
    }
    await globalState.safeRun(() async {
      _forgetTunAuthorization();
      await requestAdmin(needsTun(ref.read(patchClashConfigProvider)));
      if (ref.read(authorizedTunEnableProvider) !=
          TunAuthorizationState.authorized) {
        return;
      }
      await _restartCoreAfterAuthorization();
      // A profile that fails to apply leaves the Core privileged all the same.
      if (ref.read(coreStatusProvider) != CoreStatus.connected) return;
      if (system.isDesktop && !wantsRunning) {
        await releaseKillSwitch();
      } else if (await guardState() != GuardState.protected) {
        return;
      }
      await preferences.clearResumeAfterUpdate();
    });
  }

  @visibleForTesting
  Future<bool> requestAdmin(bool enableTun) async {
    if (!enableTun || ref.read(safeModeProvider)) {
      return true;
    }
    final authorizationState = ref.read(authorizedTunEnableProvider);
    if (authorizationState != TunAuthorizationState.none) {
      return true;
    }

    final authorizationNotifier = ref.read(
      authorizedTunEnableProvider.notifier,
    );
    authorizationNotifier.value = TunAuthorizationState.unauthorized;

    final AuthorizeCode code;
    _authorizing = true;
    try {
      code = await authorizeCore();
    } catch (_) {
      authorizationNotifier.value = TunAuthorizationState.none;
      rethrow;
    } finally {
      _authorizing = false;
    }

    switch (code) {
      case AuthorizeCode.success:
        authorizationNotifier.value = TunAuthorizationState.authorized;
        return false;
      case AuthorizeCode.none:
        authorizationNotifier.value = TunAuthorizationState.authorized;
        return true;
      case AuthorizeCode.error:
        dialogs.showBanner(
          currentAppLocalizations.tunAuthorizationFailed,
          level: BannerLevel.error,
          onTap: () => unawaited(reauthorizeCore()),
        );
        return true;
      case AuthorizeCode.notAdmin ||
          AuthorizeCode.notInApplications ||
          AuthorizeCode.unavailable:
        final state = switch (code) {
          AuthorizeCode.notAdmin => TunAuthorizationState.notAdmin,
          AuthorizeCode.notInApplications =>
            TunAuthorizationState.notInApplications,
          _ => TunAuthorizationState.unavailable,
        };
        authorizationNotifier.value = state;
        if (state.blocker(currentAppLocalizations) case final reason?) {
          dialogs.showBanner(reason, level: BannerLevel.error);
        }
        return true;
    }
  }

  /// An empty profile list is left alone: it is the first-run state, and it is
  /// what the profile stream holds before its first emission.
  @visibleForTesting
  Profile? recoverMissingProfile() {
    final profileId = ref.read(currentProfileIdProvider);
    if (profileId == null) return null;
    final profiles = ref.read(profilesProvider);
    if (profiles.isEmpty) return null;
    final fallback = profiles.first;
    commonPrint.log(
      'profile $profileId is missing, falling back to ${fallback.id}',
      logLevel: LogLevel.warning,
    );
    ref.read(currentProfileIdProvider.notifier).value = fallback.id;
    return fallback;
  }

  /// Once for each set, as every refresh falls short the same way again.
  void _tellShortfalls(int? profileId) {
    final shortfalls = _core.concordShortfalls;
    final localizations = currentAppLocalizations;
    String named(List<String> names) =>
        '${names.take(3).join(', ')}${names.length > 3 ? '…' : ''}';
    final told = [
      if (shortfalls.skippedNodes case final names when names.isNotEmpty)
        localizations.skippedNodes(names.length),
      if (shortfalls.waitingLists case final names when names.isNotEmpty)
        localizations.waitingLists(named(names)),
      if (shortfalls.unfetchedLists case final names when names.isNotEmpty)
        localizations.unfetchedLists(named(names)),
      if (shortfalls.unfetchedRuleSets case final names when names.isNotEmpty)
        localizations.unfetchedRuleSets(named(names)),
      if (shortfalls.droppedLists case final names when names.isNotEmpty)
        localizations.droppedLists(named(names)),
      for (final change in shortfalls.changedLists)
        localizations.coreRefused(change),
      if (shortfalls.refusedResolvers case final names when names.isNotEmpty)
        localizations.refusedResolvers(named(names)),
      if (shortfalls.refusesByRule) localizations.refusingRules,
    ].join('\n');
    final set = [
      profileId,
      ...shortfalls.skippedNodes,
      ...shortfalls.unfetchedLists,
      ...shortfalls.unfetchedRuleSets,
      ...shortfalls.droppedLists,
      told,
    ].join('\n');
    if (set == _toldShortfalls) return;
    _toldShortfalls = set;
    if (told.isEmpty) return;
    dialogs.showBanner(told, level: BannerLevel.warning);
  }

  /// A phone's profile whose file is gone is not fetched past the tunnel unasked.
  void _offerDownload(Profile profile) => dialogs.showBanner(
    currentAppLocalizations.profileFileMissing,
    level: BannerLevel.error,
    onTap: () => unawaited(
      globalState.safeRun(
        () => ref.read(profilesActionProvider.notifier).refreshProfile(profile),
      ),
    ),
  );

  Future<_SetupTaskResult> _setupConfig({
    bool force = false,
    bool silence = false,
    Future<void> Function()? preloadInvoke,
    void Function(String message)? onError,
    FutureOr Function()? onUpdated,
  }) async {
    var profile = ref.read(currentProfileProvider) ?? recoverMissingProfile();
    final awaitsDownload =
        _core.hostOwnsTun &&
        profile != null &&
        FlClashHttpOverrides.noRouteFor(ref.read) != null &&
        await profile.isFileMissing;
    // A refresh failure is surfaced by safeRun; setup keeps the old profile.
    final nextProfile = _core.isConcord || awaitsDownload
        ? null
        : await globalState.safeRun(
            () => profile?.checkAndUpdateAndCopy(
              validate: (path, key) => _core.validateProfile(path, key),
            ),
          );
    if (nextProfile != null) {
      profile = nextProfile;
      ref.read(profilesProvider.notifier).put(nextProfile);
    }
    commonPrint.log('setup ===> ${profile?.realLabel}');
    final patchConfig = ref.read(patchClashConfigProvider);
    final shouldContinueSetup = await requestAdmin(needsTun(patchConfig));
    if (!shouldContinueSetup) {
      return _SetupTaskResult.handoffToCoreRestart;
    }
    final pushWatch = Stopwatch()..start();
    final realPatchConfig = _effectivePatchConfig(patchConfig);
    final networkSetting = ref.read(networkSettingProvider);
    SetupState? setupState;
    String? failure;
    void fail(String message) {
      failure ??= message;
      if (_onSetupError case final report?) {
        report(message);
      } else if (preloadInvoke == null && !_core.concordRunning) {
        dialogs.showBanner(message, level: BannerLevel.error);
      }
    }

    final tell = onError ?? (_core.isConcord ? fail : _onSetupError);
    final realProfile = await globalState.safeRun(
      () async {
        final state = await ref.read(setupStateProvider(profile?.id).future);
        setupState = state;
        return getProfile(setupState: state, patchConfig: realPatchConfig);
      },
      title: 'build profile',
      onError: tell,
    );
    final profileFailed = realProfile == null;
    if (awaitsDownload && profile != null) _offerDownload(profile);
    final keepsRun = _phoneRun.isUp;
    if (profileFailed && keepsRun) {
      _phoneRun.returnToApplied();
      await preloadInvoke?.call();
      return _SetupTaskResult.failed;
    }
    if (_core.isConcord && profile?.id != ref.read(currentProfileIdProvider)) {
      return _SetupTaskResult.failed;
    }
    final setupParams = _setupParams.copyWith(base: realProfile?.base);
    final inputs = switch (setupState) {
      final state? when !profileFailed => (
        state,
        realPatchConfig,
        networkSetting,
        _appliedParams,
        _takeSites(realProfile.sites),
      ),
      _ => null,
    };
    final yamlString = realProfile?.yaml ?? '';
    final yamlMd5 = realProfile?.md5 ?? '';
    final startAfterApply = preloadInvoke == null || !_core.isConcord
        ? preloadInvoke
        : () {
            if (profile?.id != ref.read(currentProfileIdProvider)) {
              throw const CoreMethodException(
                code: 'core_unavailable',
                message: 'The selected Concord profile changed during setup',
              );
            }
            return preloadInvoke();
          };
    if (!profileFailed && yamlMd5 == globalState.lastConfigMd5 && !force) {
      _appliedInputs = inputs;
      _phoneRun.onApplied(profile?.id);
      globalState.lastConfigCounts = realProfile.counts;
      await startAfterApply?.call();
      return _SetupTaskResult.completed;
    }
    final before = (
      inputs: _appliedInputs,
      md5: globalState.lastConfigMd5,
      counts: globalState.lastConfigCounts,
    );
    // Concord checks this itself. An empty set of providers is written inline.
    final losesServers =
        keepsRun &&
        (before.counts?.proxies ?? 0) > 0 &&
        realProfile?.counts.proxies == 0 &&
        !yamlString.contains('proxy-providers:\n');
    final configFile = File(await appPath.configFilePath);
    final appliedConfig = keepsRun && await configFile.exists()
        ? await configFile.readAsBytes()
        : null;
    // Go answers a config it rejects by running its built-in default, which
    // has no proxies, so until this push succeeds no applied config is known.
    _appliedInputs = null;
    globalState.lastConfigMd5 = null;
    globalState.lastConfigCounts = null;
    if (system.isMobile) {
      await ref.read(vpnOptionsProvider.future);
      final sharedState = ref.read(sharedStateProvider);
      await preferences.saveShareState(sharedState);
      await preferences.saveAppliedConfigMd5(null);
      if (system.isIOS) {
        await service?.syncState(sharedState);
      }
    }
    // Recaptured so _start's catch can roll back after safeRun swallows it.
    (Object, StackTrace)? handoffFailure;
    var setupFailed = false;
    var needsNewCore = false;
    var refused = profileFailed;
    var kept = false;
    await globalState.loadingRun(
      () async {
        try {
          if (profileFailed && _core.isConcord) {
            setupFailed = true;
            if (preloadInvoke != null) {
              handoffFailure = (
                MessageException(failure ?? ''),
                StackTrace.current,
              );
            }
            if (_core.concordRunning) return;
            try {
              await _core.failConcordRun();
            } finally {
              ref.read(groupsProvider.notifier).value = [];
              ref.read(noSupportedNodesProvider.notifier).value = false;
            }
            return;
          }
          if (setupParams.base == null) {
            await configFile.writeAsStringAtomically(yamlString);
          }
          final profileId = profile?.id;
          if (profileId != null) {
            // A Core that ran elevated may have left these root-owned; it
            // reclaims them once it runs elevated again, so the config goes on.
            try {
              await appPath.ensureProviderDirs(profileId);
            } on FileSystemException catch (error) {
              commonPrint.log(
                'provider directories unavailable: ${compactError(error)}',
                logLevel: LogLevel.warning,
              );
            }
          }
          try {
            if (keepsRun) await startAfterApply?.call();
            if (losesServers) {
              throw CoreMethodException(
                code: 'config_kept',
                message: currentAppLocalizations.noSupportedNodes,
              );
            }
            await _core.setupConfig(
              params: setupParams,
              preloadInvoke: keepsRun ? null : startAfterApply,
            );
          } on CoreMethodException catch (error) {
            if (error.code == 'config_kept') {
              _appliedInputs = before.inputs;
              globalState.lastConfigMd5 = before.md5;
              globalState.lastConfigCounts = before.counts;
              // The next run may start from the file, without the app.
              if (appliedConfig case final bytes?) {
                await configFile.safeWriteAsBytes(bytes);
              }
              await preferences.saveAppliedConfigMd5(before.md5);
              kept = true;
              throw MessageException(error.message);
            }
            if (_core.isConcord || error.code != 'config_rejected') {
              rethrow;
            }
            globalState.lastConfigCounts = configCountsOf(const {});
            await globalState.safeRun(() => onUpdated?.call());
            throw MessageException(error.message);
          }
        } catch (e, s) {
          if (!_core.concordRunning) {
            if (_core.isConcord) ref.read(groupsProvider.notifier).value = [];
            ref.read(noSupportedNodesProvider.notifier).value =
                e is CoreMethodException && e.code == 'no_supported_nodes';
          }
          setupFailed = true;
          // A restart gives the Core it starts just one try.
          if (concordNeedsNewCore(e) && !_isRestarting) {
            needsNewCore = !_stopped;
            return;
          }
          refused =
              e is CoreMethodException &&
              e.code != 'failed' &&
              concordServiceFaults(e).isEmpty &&
              !isUnansweredCoreError(e);
          if (preloadInvoke != null) handoffFailure = (e, s);
          rethrow;
        }
        globalState.lastConfigMd5 = yamlMd5;
        _phoneRun.onApplied(profile?.id);
        ref.invalidate(activeRulesProvider);
        globalState.lastConfigCounts =
            realProfile?.counts ?? configCountsOf(const {});
        _appliedInputs = inputs;
        _working = (
          profileId: profile?.id,
          patch: patchConfig,
          network: networkSetting,
        );
        _noteProfile(profile?.id);
        ref.read(noSupportedNodesProvider.notifier).value = false;
        _tellShortfalls(profile?.id);
        if (system.isMobile) {
          await preferences.saveAppliedConfigMd5(yamlMd5);
        }
        await onUpdated?.call();
      },
      silence: true,
      tag: !silence ? LoadingTag.proxies : null,
      onError: tell,
    );
    _lastPushDuration = pushWatch.elapsed;
    if (needsNewCore) return _SetupTaskResult.handoffToCoreRestart;
    if (kept) _phoneRun.returnToApplied();
    final applying = _profilesIn(profile?.id, setupState);
    if (setupFailed && _core.isConcord) {
      // What was only tried is taken back by whoever did, and not told here.
      final tried = onError != null;
      final putBack =
          refused &&
          !tried &&
          _core.concordCapabilities != null &&
          await _settleProfiles(applying, refused: true);
      if (_core.concordRunning) {
        _appliedInputs = before.inputs;
        globalState.lastConfigMd5 = before.md5;
        globalState.lastConfigCounts = before.counts;
        if (!tried) {
          _keepRun(
            profile?.id,
            failure ?? '',
            patch: patchConfig,
            network: networkSetting,
            putBack: putBack,
          );
        }
      } else if (tried) {
        _setLocalRunning(false);
      } else {
        if (putBack) _noteProfile(profile?.id, failure);
        if (preloadInvoke == null) _onRunGone(failure ?? '');
      }
    } else if (!setupFailed && system.isDesktop) {
      await _settleProfiles(applying, refused: false);
    }
    if (handoffFailure != null) {
      Error.throwWithStackTrace(handoffFailure!.$1, handoffFailure!.$2);
    }
    if (setupFailed || profileFailed) {
      return _SetupTaskResult.failed;
    }
    return _SetupTaskResult.completed;
  }
}

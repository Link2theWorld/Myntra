part of '../action.dart';

@Riverpod(keepAlive: true)
class ProxiesAction extends _$ProxiesAction {
  CoreController get _core => ref.read(coreHandlerProvider);

  final List<Delay> _bufferedDelays = [];

  Timer? _delayFlushTimer;

  final Map<String, String> _pendingSelectedRollback = {};
  StreamSubscription<Object?>? _concordGroups;
  int _concordRefresh = 0;

  @override
  void build() {
    ref.onDispose(() {
      _delayFlushTimer?.cancel();
      unawaited(_concordGroups?.cancel());
    });
    ref.listen(coreStatusProvider, (_, next) {
      if (next != CoreStatus.connected) {
        dropBufferedDelays();
        if (_core.isConcord) {
          _concordRefresh++;
          unawaited(_concordGroups?.cancel());
          _concordGroups = null;
          ref.read(groupsProvider.notifier).value = [];
        }
      }
    });
  }

  void dropBufferedDelays() {
    _delayFlushTimer?.cancel();
    _delayFlushTimer = null;
    _bufferedDelays.clear();
  }

  void _flushDelays() {
    final delays = List.of(_bufferedDelays);
    dropBufferedDelays();
    ref.read(delayDataSourceProvider.notifier).setDelays(delays);
  }

  void updateGroupsDebounce([Duration? duration]) {
    debouncer.call(FunctionTag.updateGroups, updateGroups, duration: duration);
  }

  void changeProxyDebounce(String groupName, String proxyName) {
    if (_core.isConcord) {
      unawaited(changeProxy(groupName: groupName, proxyName: proxyName));
      return;
    }
    _pendingSelectedRollback.putIfAbsent(
      groupName,
      () => _currentSelectedName(groupName),
    );
    ref
        .read(profilesActionProvider.notifier)
        .updateCurrentSelectedMap(groupName, proxyName);
    debouncer.call((FunctionTag.changeProxy, groupName), (
      String groupName,
      String proxyName,
    ) async {
      await changeProxy(groupName: groupName, proxyName: proxyName);
      updateGroupsDebounce();
    }, args: [groupName, proxyName]);
  }

  String _currentSelectedName(String groupName) {
    return ref.read(currentProfileProvider)?.selectedMap[groupName] ?? '';
  }

  Future<void> updateGroups() async {
    if (_core.isConcord) {
      await _updateConcordGroups();
      return;
    }
    try {
      ref.read(groupsProvider.notifier).value = await retry(
        task: () async {
          final sortType = ref.read(
            proxiesStyleSettingProvider.select((state) => state.sortType),
          );
          final delayMap = ref.read(delayDataSourceProvider);
          final selectedMap = ref.read(
            currentProfileProvider.select((state) => state?.selectedMap ?? {}),
          );
          try {
            return await _core.getProxiesGroups(
              selectedMap: selectedMap,
              sortType: sortType,
              delayMap: delayMap,
              defaultTestUrl: defaultTestUrl,
            );
          } catch (e) {
            commonPrint.log(
              'updateGroups error: $e',
              logLevel: coreFailureLogLevel(e),
            );
            return [];
          }
        },
        retryIf: (res) => res.isEmpty,
      );
    } catch (e) {
      // The Core failure path already runs inside the retry task above; a
      // throw here only means ref.read hit a disposed container or the
      // groupsProvider write itself failed.
      commonPrint.log(
        'updateGroups failed: $e',
        logLevel: coreFailureLogLevel(e),
      );
    }
  }

  Future<void> _updateConcordGroups() async {
    final profileId = ref.read(currentProfileIdProvider);
    final revision = ++_concordRefresh;
    _concordGroups ??= _core.concordProxyChanges()?.listen(
      (_) => updateGroupsDebounce(),
      onError: (Object error) => commonPrint.log(
        'Concord proxy watch: $error',
        logLevel: coreFailureLogLevel(error),
      ),
      onDone: () => _concordGroups = null,
    );
    try {
      final groups = await _core.getProxiesGroups(
        selectedMap: const {},
        sortType: ref.read(proxiesStyleSettingProvider).sortType,
        delayMap: ref.read(delayDataSourceProvider),
        defaultTestUrl: defaultTestUrl,
      );
      final selections = profileId == null
          ? null
          : await _core.concordProfileSelections(profileId);
      if (!ref.mounted ||
          revision != _concordRefresh ||
          profileId != ref.read(currentProfileIdProvider)) {
        return;
      }
      ref.read(groupsProvider.notifier).value =
          globalState.lastConfigMd5 == null ||
              (profileId != null && selections == null)
          ? []
          : groups;
      final profile = ref.read(currentProfileProvider);
      if (profile != null &&
          globalState.lastConfigMd5 != null &&
          selections != null &&
          !const MapEquality<String, String>().equals(
            profile.selectedMap,
            selections,
          )) {
        ref
            .read(profilesProvider.notifier)
            .put(profile.copyWith(selectedMap: selections));
      }
    } catch (error) {
      commonPrint.log(
        'Concord proxy groups: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
  }

  void updateCurrentGroupName(String groupName) {
    final profile = ref.read(currentProfileProvider);
    if (profile == null || profile.currentGroupName == groupName) return;
    ref
        .read(profilesProvider.notifier)
        .put(profile.copyWith(currentGroupName: groupName));
  }

  void setDelay(Delay delay) {
    _bufferedDelays.add(delay);
    _delayFlushTimer ??= Timer(renderThrottleDuration, _flushDelays);
  }

  Future<void> changeProxy({
    required String groupName,
    required String proxyName,
  }) async {
    if (_core.isConcord) {
      final profileId = ref.read(currentProfileIdProvider);
      if (profileId == null) return;
      try {
        final result = await _core.selectConcordProfileProxy(
          profileId,
          ChangeProxyParams(groupName: groupName, proxyName: proxyName),
        );
        if (!ref.mounted) return;
        await updateGroups();
        if (ref.mounted &&
            result.changed &&
            profileId == ref.read(currentProfileIdProvider)) {
          ref.read(routeTrackerProvider.notifier).markPicked();
        }
      } catch (error) {
        if (!ref.mounted) return;
        commonPrint.log(
          'Concord proxy select: $error',
          logLevel: coreFailureLogLevel(error),
        );
        dialogs.showBanner(
          currentAppLocalizations.changeProxyFailedTip,
          level: BannerLevel.error,
        );
      }
      return;
    }
    final profilesAction = ref.read(profilesActionProvider.notifier);
    final rollbackName =
        _pendingSelectedRollback.remove(groupName) ??
        _currentSelectedName(groupName);
    profilesAction.updateCurrentSelectedMap(groupName, proxyName);
    final ChangeProxyResult result;
    try {
      result = await _core.changeProxy(
        ChangeProxyParams(groupName: groupName, proxyName: proxyName),
      );
      if (result.message.isNotEmpty) {
        throw MessageException(result.message);
      }
    } catch (error) {
      commonPrint.log(
        'changeProxy($groupName -> $proxyName) failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
      profilesAction.updateCurrentSelectedMap(groupName, rollbackName);
      dialogs.showBanner(
        currentAppLocalizations.changeProxyFailedTip,
        level: BannerLevel.error,
      );
      return;
    }
    if (!result.changed) {
      return;
    }
    try {
      if (ref.read(appSettingProvider).closeConnections) {
        await _core.closeConnections();
      } else {
        await _core.resetConnections();
      }
    } catch (error) {
      commonPrint.log(
        'changeProxy($groupName -> $proxyName) connection reset failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
    // After the reset, which closes the probes out through the tunnel too.
    ref.read(routeTrackerProvider.notifier).markPicked();
  }
}

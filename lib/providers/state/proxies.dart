part of '../state.dart';

@riverpod
GroupsState currentGroupsState(Ref ref) {
  final mode = ref.watch(
    patchClashConfigProvider.select((state) => state.mode),
  );
  final groups = ref.watch(groupsProvider);
  final shown = switch (mode) {
    Mode.direct => const <Group>[],
    Mode.global => groups,
    Mode.rule => groups.where((item) => item.hidden == false),
  };
  return GroupsState(value: shown.map(_withoutSelection).toList());
}

Group _withoutSelection(Group group) {
  final all = group.all.any(_hasSelection)
      ? [
          for (final proxy in group.all)
            _hasSelection(proxy) ? proxy.copyWith(now: '') : proxy,
        ]
      : group.all;
  return group.copyWith(now: '', all: all);
}

bool _hasSelection(Proxy proxy) => proxy.now?.isNotEmpty ?? false;

@riverpod
ProxyState proxyState(Ref ref) {
  final suspend = ref.watch(suspendProvider);
  final isStart = ref.watch(runTimeProvider.select((state) => state != null));
  final isHeld = ref.watch(
    siteRulesApplyingProvider.select((phase) => phase != SiteRulesPhase.none),
  );
  final systemProxySelector = ref.watch(
    networkSettingProvider.select(
      (state) => SystemProxySelectorState(
        systemProxy: state.systemProxy,
        bypassDomain: state.bypassDomain,
        pacScript: state.pacMode ? state.pacScript : null,
      ),
    ),
  );
  final mixedPort = ref.watch(
    patchClashConfigProvider.select((state) => state.mixedPort),
  );
  return ProxyState(
    isStart: !suspend && (isStart || isHeld),
    systemProxy: systemProxySelector.systemProxy,
    bassDomain: systemProxySelector.bypassDomain,
    port: mixedPort,
    pacScript: systemProxySelector.pacScript,
  );
}

/// Watching the delay map instead would drop nodes one probe at a time, and
/// reading it on any other rebuild would drop them whenever something
/// unrelated changed mid-test.
@riverpod
DelayMap delaysAtLastTestBatch(Ref ref) {
  ref.watch(sortNumProvider);
  ref.listen(delayDataSourceProvider.select((state) => state.isEmpty), (
    _,
    isEmpty,
  ) {
    if (isEmpty) ref.invalidateSelf();
  });
  return {
    for (final entry in ref.read(delayDataSourceProvider).entries)
      entry.key: {...entry.value},
  };
}

/// The group the Core builds from every node of the profile.
const myntraGroup = 'Myntra';

/// What a group can hold besides nodes.
const builtinOutbounds = {'REJECT', 'REJECT-DROP', 'DIRECT', 'PASS'};

/// The group Home lists and picks from. A Concord profile that routes by its
/// own rules has Home pick for the group those send everything else to.
@riverpod
String serverGroup(Ref ref) {
  final groups = ref.watch(groupsProvider);
  final target = ref.read(coreHandlerProvider).concordMatchTarget;
  return groups.any(
        (group) => group.name == target && group.type == GroupType.Selector,
      )
      ? target!
      : myntraGroup;
}

/// The server in use left the subscription, and what Home goes by refuses until
/// another is picked.
@riverpod
bool serverGone(Ref ref) {
  final groups = ref.watch(groupsProvider);
  final seen = <String>{};
  String? name = ref.watch(serverGroupProvider);
  while (name != null && seen.add(name)) {
    if (name == concordBlockedGroup) return true;
    name = groups.getGroup(name)?.now;
  }
  return false;
}

@riverpod
GroupsState visibleGroupsState(Ref ref) {
  return _hideTimeoutProxies(ref, ref.watch(currentGroupsStateProvider));
}

GroupsState _hideTimeoutProxies(Ref ref, GroupsState groups) {
  final hideTimeoutProxies = ref.watch(
    proxiesStyleSettingProvider.select((state) => state.hideTimeoutProxies),
  );
  if (!hideTimeoutProxies) {
    return groups;
  }
  return groups.copyWith(
    value: computeHideTimeout(
      groups: groups.value,
      allGroups: ref.watch(groupsProvider),
      delayMap: ref.watch(delaysAtLastTestBatchProvider),
      selectedMap: ref.watch(selectedMapProvider),
      defaultTestUrl: ref.watch(realTestUrlProvider()),
    ),
  );
}

@riverpod
bool isStart(Ref ref) {
  return ref.watch(runTimeProvider.select((state) => state != null));
}

/// Whether the run asked for carries traffic yet.
@riverpod
bool isRunUp(Ref ref) =>
    ref.watch(isStartProvider) && !ref.watch(serviceStartingProvider);

@riverpod
String realTestUrl(Ref ref, [String? testUrl]) {
  final currentTestUrl = ref.watch(
    patchClashConfigProvider.select((state) => state.testUrl),
  );
  return testUrl.takeFirstValid([currentTestUrl]);
}

@riverpod
int? delay(Ref ref, {required String proxyName, String? testUrl}) {
  final currentTestUrl = ref.watch(realTestUrlProvider(testUrl));
  final proxyState = ref.watch(realSelectedProxyStateProvider(proxyName));
  final effectiveTestUrl = proxyState.testUrl.takeFirstValid([currentTestUrl]);
  final effectiveProxyName = proxyState.proxyName;
  return ref.watch(
    delayDataSourceProvider.select(
      (state) => state[effectiveTestUrl]?[effectiveProxyName],
    ),
  );
}

@riverpod
Map<String, String> selectedMap(Ref ref) {
  final selectedMap = ref.watch(
    currentProfileProvider.select((state) => state?.selectedMap ?? {}),
  );
  return selectedMap;
}

@riverpod
Map<String, Group> groupsByName(Ref ref) =>
    indexGroupsByName(ref.watch(groupsProvider));

@riverpod
SelectedProxyState realSelectedProxyState(Ref ref, String proxyName) {
  final groupsByName = ref.watch(groupsByNameProvider);
  final selectedMap = ref.watch(selectedMapProvider);
  return computeRealSelectedProxyState(
    proxyName,
    groups: const [],
    selectedMap: selectedMap,
    groupsByName: groupsByName,
  );
}

@riverpod
String? proxyName(Ref ref, String groupName) {
  final proxyName = ref.watch(
    selectedMapProvider.select((state) => state[groupName]),
  );
  return proxyName;
}

@riverpod
String? selectedProxyName(Ref ref, String groupName) {
  final proxyName = ref.watch(proxyNameProvider(groupName));
  final group = ref.watch(
    groupsByNameProvider.select((state) => state[groupName]),
  );
  return group?.getCurrentSelectedName(proxyName ?? '');
}

@riverpod
({int sortNum, ProxiesSortType sortType}) needUpdateGroups(Ref ref) => (
  sortNum: ref.watch(sortNumProvider),
  sortType: ref.watch(
    proxiesStyleSettingProvider.select((state) => state.sortType),
  ),
);

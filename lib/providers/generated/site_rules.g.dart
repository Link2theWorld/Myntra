// GENERATED CODE - DO NOT MODIFY BY HAND

part of '../site_rules.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(siteRuleKeeper)
final siteRuleKeeperProvider = SiteRuleKeeperProvider._();

final class SiteRuleKeeperProvider
    extends $FunctionalProvider<SiteRuleStore, SiteRuleStore, SiteRuleStore>
    with $Provider<SiteRuleStore> {
  SiteRuleKeeperProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'siteRuleKeeperProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$siteRuleKeeperHash();

  @$internal
  @override
  $ProviderElement<SiteRuleStore> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SiteRuleStore create(Ref ref) {
    return siteRuleKeeper(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SiteRuleStore value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SiteRuleStore>(value),
    );
  }
}

String _$siteRuleKeeperHash() => r'42950b4e6677b4c0c6c82737eaf9a7dcb17e55f5';

@ProviderFor(SiteRulesApplying)
final siteRulesApplyingProvider = SiteRulesApplyingProvider._();

final class SiteRulesApplyingProvider
    extends $NotifierProvider<SiteRulesApplying, SiteRulesPhase> {
  SiteRulesApplyingProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'siteRulesApplyingProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$siteRulesApplyingHash();

  @$internal
  @override
  SiteRulesApplying create() => SiteRulesApplying();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SiteRulesPhase value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SiteRulesPhase>(value),
    );
  }
}

String _$siteRulesApplyingHash() => r'b980302529b720f77273d2c9168fbb63917a937d';

abstract class _$SiteRulesApplying extends $Notifier<SiteRulesPhase> {
  SiteRulesPhase build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<SiteRulesPhase, SiteRulesPhase>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<SiteRulesPhase, SiteRulesPhase>,
              SiteRulesPhase,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(SiteRuleList)
final siteRuleListProvider = SiteRuleListProvider._();

final class SiteRuleListProvider
    extends $NotifierProvider<SiteRuleList, SiteRulesState> {
  SiteRuleListProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'siteRuleListProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$siteRuleListHash();

  @$internal
  @override
  SiteRuleList create() => SiteRuleList();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SiteRulesState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SiteRulesState>(value),
    );
  }
}

String _$siteRuleListHash() => r'b7b9dfe8c6b9335886743520aca83eda5bec68c5';

abstract class _$SiteRuleList extends $Notifier<SiteRulesState> {
  SiteRulesState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<SiteRulesState, SiteRulesState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<SiteRulesState, SiteRulesState>,
              SiteRulesState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// What became of each rule in the profile in use, by the last plan for it.

@ProviderFor(SiteRuleStates)
final siteRuleStatesProvider = SiteRuleStatesProvider._();

/// What became of each rule in the profile in use, by the last plan for it.
final class SiteRuleStatesProvider
    extends $NotifierProvider<SiteRuleStates, Map<int, SiteRuleState>> {
  /// What became of each rule in the profile in use, by the last plan for it.
  SiteRuleStatesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'siteRuleStatesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$siteRuleStatesHash();

  @$internal
  @override
  SiteRuleStates create() => SiteRuleStates();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Map<int, SiteRuleState> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Map<int, SiteRuleState>>(value),
    );
  }
}

String _$siteRuleStatesHash() => r'408ef2357f51d31e786cb004d2c597956f31c749';

/// What became of each rule in the profile in use, by the last plan for it.

abstract class _$SiteRuleStates extends $Notifier<Map<int, SiteRuleState>> {
  Map<int, SiteRuleState> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<Map<int, SiteRuleState>, Map<int, SiteRuleState>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Map<int, SiteRuleState>, Map<int, SiteRuleState>>,
              Map<int, SiteRuleState>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The sites that see the real address by their rule, and those that do not open
/// as the server of theirs is gone.

@ProviderFor(siteRuleCounts)
final siteRuleCountsProvider = SiteRuleCountsProvider._();

/// The sites that see the real address by their rule, and those that do not open
/// as the server of theirs is gone.

final class SiteRuleCountsProvider
    extends
        $FunctionalProvider<
          ({int blocked, int direct}),
          ({int blocked, int direct}),
          ({int blocked, int direct})
        >
    with $Provider<({int blocked, int direct})> {
  /// The sites that see the real address by their rule, and those that do not open
  /// as the server of theirs is gone.
  SiteRuleCountsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'siteRuleCountsProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$siteRuleCountsHash();

  @$internal
  @override
  $ProviderElement<({int blocked, int direct})> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ({int blocked, int direct}) create(Ref ref) {
    return siteRuleCounts(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(({int blocked, int direct}) value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<({int blocked, int direct})>(value),
    );
  }
}

String _$siteRuleCountsHash() => r'fee664dd036e596b91b2351e0601abda974b0897';

@ProviderFor(siteRuleHits)
final siteRuleHitsProvider = SiteRuleHitsProvider._();

final class SiteRuleHitsProvider
    extends $FunctionalProvider<SiteRuleHits, SiteRuleHits, SiteRuleHits>
    with $Provider<SiteRuleHits> {
  SiteRuleHitsProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'siteRuleHitsProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$siteRuleHitsHash();

  @$internal
  @override
  $ProviderElement<SiteRuleHits> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  SiteRuleHits create(Ref ref) {
    return siteRuleHits(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(SiteRuleHits value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<SiteRuleHits>(value),
    );
  }
}

String _$siteRuleHitsHash() => r'57f949cfa6e92da1a7defb04935aace70d65e48a';

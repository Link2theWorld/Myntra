// GENERATED CODE - DO NOT MODIFY BY HAND

part of '../action.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(CommonAction)
final commonActionProvider = CommonActionProvider._();

final class CommonActionProvider extends $NotifierProvider<CommonAction, void> {
  CommonActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'commonActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$commonActionHash();

  @$internal
  @override
  CommonAction create() => CommonAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$commonActionHash() => r'8b01b0a1d001183a7e700a0ea8438a3eedbf62c7';

abstract class _$CommonAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// The release About offers to roll back to, read again each time it opens.

@ProviderFor(rollbackRelease)
final rollbackReleaseProvider = RollbackReleaseProvider._();

/// The release About offers to roll back to, read again each time it opens.

final class RollbackReleaseProvider
    extends $FunctionalProvider<AsyncValue<String?>, String?, FutureOr<String?>>
    with $FutureModifier<String?>, $FutureProvider<String?> {
  /// The release About offers to roll back to, read again each time it opens.
  RollbackReleaseProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'rollbackReleaseProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$rollbackReleaseHash();

  @$internal
  @override
  $FutureProviderElement<String?> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String?> create(Ref ref) {
    return rollbackRelease(ref);
  }
}

String _$rollbackReleaseHash() => r'28903b37e07fe44ad6582a45a20e171ebdf3aa0f';

@ProviderFor(SetupAction)
final setupActionProvider = SetupActionProvider._();

final class SetupActionProvider extends $NotifierProvider<SetupAction, void> {
  SetupActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'setupActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$setupActionHash();

  @$internal
  @override
  SetupAction create() => SetupAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$setupActionHash() => r'4bf5dcb7dafb7acffaf41ad84e1cac4b944e3e46';

abstract class _$SetupAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(RouterMode)
final routerModeProvider = RouterModeProvider._();

final class RouterModeProvider
    extends $NotifierProvider<RouterMode, RouterModeState> {
  RouterModeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'routerModeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$routerModeHash();

  @$internal
  @override
  RouterMode create() => RouterMode();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(RouterModeState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<RouterModeState>(value),
    );
  }
}

String _$routerModeHash() => r'2fb936809adb0e85dbf9d8ab371f54f26e97ebc1';

abstract class _$RouterMode extends $Notifier<RouterModeState> {
  RouterModeState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<RouterModeState, RouterModeState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<RouterModeState, RouterModeState>,
              RouterModeState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(BackupAction)
final backupActionProvider = BackupActionProvider._();

final class BackupActionProvider extends $NotifierProvider<BackupAction, void> {
  BackupActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'backupActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$backupActionHash();

  @$internal
  @override
  BackupAction create() => BackupAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$backupActionHash() => r'06952f3309e69e73fbc5d4f1bbd4984e751be40a';

abstract class _$BackupAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(CoreAction)
final coreActionProvider = CoreActionProvider._();

final class CoreActionProvider extends $NotifierProvider<CoreAction, void> {
  CoreActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'coreActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$coreActionHash();

  @$internal
  @override
  CoreAction create() => CoreAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$coreActionHash() => r'255aff014f7c46d7aee64d6d00e6e414ac34042a';

abstract class _$CoreAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Brings a Concord run back once its Core dies. It only asks for restarts:
/// `DesktopCoreLifecycle` owns the process.

@ProviderFor(RecoveryAction)
final recoveryActionProvider = RecoveryActionProvider._();

/// Brings a Concord run back once its Core dies. It only asks for restarts:
/// `DesktopCoreLifecycle` owns the process.
final class RecoveryActionProvider
    extends $NotifierProvider<RecoveryAction, void> {
  /// Brings a Concord run back once its Core dies. It only asks for restarts:
  /// `DesktopCoreLifecycle` owns the process.
  RecoveryActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'recoveryActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$recoveryActionHash();

  @$internal
  @override
  RecoveryAction create() => RecoveryAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$recoveryActionHash() => r'd28e3f402fe7b4a46365f71bfa8681c057c7371a';

/// Brings a Concord run back once its Core dies. It only asks for restarts:
/// `DesktopCoreLifecycle` owns the process.

abstract class _$RecoveryAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// What a phone's VPN service tells of its run, which it never lets go of by
/// itself: it keeps the old settings where new ones fail, or holds traffic.

@ProviderFor(PhoneRunAction)
final phoneRunActionProvider = PhoneRunActionProvider._();

/// What a phone's VPN service tells of its run, which it never lets go of by
/// itself: it keeps the old settings where new ones fail, or holds traffic.
final class PhoneRunActionProvider
    extends $NotifierProvider<PhoneRunAction, void> {
  /// What a phone's VPN service tells of its run, which it never lets go of by
  /// itself: it keeps the old settings where new ones fail, or holds traffic.
  PhoneRunActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'phoneRunActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$phoneRunActionHash();

  @$internal
  @override
  PhoneRunAction create() => PhoneRunAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$phoneRunActionHash() => r'964591450879bb76e50da9db034354186422c798';

/// What a phone's VPN service tells of its run, which it never lets go of by
/// itself: it keeps the old settings where new ones fail, or holds traffic.

abstract class _$PhoneRunAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(SystemAction)
final systemActionProvider = SystemActionProvider._();

final class SystemActionProvider extends $NotifierProvider<SystemAction, void> {
  SystemActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'systemActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$systemActionHash();

  @$internal
  @override
  SystemAction create() => SystemAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$systemActionHash() => r'a8a1bb763247ecfacd109d7469cdf197aec21548';

abstract class _$SystemAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(StoreAction)
final storeActionProvider = StoreActionProvider._();

final class StoreActionProvider extends $NotifierProvider<StoreAction, void> {
  StoreActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'storeActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$storeActionHash();

  @$internal
  @override
  StoreAction create() => StoreAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$storeActionHash() => r'13661c66fc9d191d92d43cb9d26f3e48a3aa7398';

abstract class _$StoreAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(ThemeAction)
final themeActionProvider = ThemeActionProvider._();

final class ThemeActionProvider extends $NotifierProvider<ThemeAction, void> {
  ThemeActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'themeActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$themeActionHash();

  @$internal
  @override
  ThemeAction create() => ThemeAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$themeActionHash() => r'f33484cafdb1c8dec472f86f03ed4136c12770a0';

abstract class _$ThemeAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(ProxiesAction)
final proxiesActionProvider = ProxiesActionProvider._();

final class ProxiesActionProvider
    extends $NotifierProvider<ProxiesAction, void> {
  ProxiesActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'proxiesActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$proxiesActionHash();

  @$internal
  @override
  ProxiesAction create() => ProxiesAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$proxiesActionHash() => r'f16d70c11002ef201cee4fe4fca68636071b9ada';

abstract class _$ProxiesAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(ProfilesAction)
final profilesActionProvider = ProfilesActionProvider._();

final class ProfilesActionProvider
    extends $NotifierProvider<ProfilesAction, void> {
  ProfilesActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'profilesActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$profilesActionHash();

  @$internal
  @override
  ProfilesAction create() => ProfilesAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$profilesActionHash() => r'4e49839bdc84a3f37c8b0f14e46bdb5f4ebd0283';

abstract class _$ProfilesAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(ClashProvidersAction)
final clashProvidersActionProvider = ClashProvidersActionProvider._();

final class ClashProvidersActionProvider
    extends $NotifierProvider<ClashProvidersAction, void> {
  ClashProvidersActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'clashProvidersActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$clashProvidersActionHash();

  @$internal
  @override
  ClashProvidersAction create() => ClashProvidersAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$clashProvidersActionHash() =>
    r'9066453cfadb2231a063e15687e26bf2601f1a70';

abstract class _$ClashProvidersAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Changes the rules for single sites and has a run go by them at once. Those
/// the Core does not take are taken back, and the run goes on as it was.

@ProviderFor(SiteRulesAction)
final siteRulesActionProvider = SiteRulesActionProvider._();

/// Changes the rules for single sites and has a run go by them at once. Those
/// the Core does not take are taken back, and the run goes on as it was.
final class SiteRulesActionProvider
    extends $NotifierProvider<SiteRulesAction, void> {
  /// Changes the rules for single sites and has a run go by them at once. Those
  /// the Core does not take are taken back, and the run goes on as it was.
  SiteRulesActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'siteRulesActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$siteRulesActionHash();

  @$internal
  @override
  SiteRulesAction create() => SiteRulesAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$siteRulesActionHash() => r'4f3c471faf162b95f2242f54a6c48f57a7e74f30';

/// Changes the rules for single sites and has a run go by them at once. Those
/// the Core does not take are taken back, and the run goes on as it was.

abstract class _$SiteRulesAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(ResourcesAction)
final resourcesActionProvider = ResourcesActionProvider._();

final class ResourcesActionProvider
    extends $NotifierProvider<ResourcesAction, void> {
  ResourcesActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'resourcesActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$resourcesActionHash();

  @$internal
  @override
  ResourcesAction create() => ResourcesAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$resourcesActionHash() => r'fa670ad71efeee34a65350c1482f062135d7c27f';

abstract class _$ResourcesAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

@ProviderFor(UpdatingAction)
final updatingActionProvider = UpdatingActionProvider._();

final class UpdatingActionProvider
    extends $NotifierProvider<UpdatingAction, void> {
  UpdatingActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updatingActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updatingActionHash();

  @$internal
  @override
  UpdatingAction create() => UpdatingAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$updatingActionHash() => r'f98e26e80cc700f84e880393d0b280a08c37789b';

abstract class _$UpdatingAction extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Takes in what an older version left, on a start and after a restore, and
/// holds what somebody has yet to be told is gone.

@ProviderFor(UpgradeAction)
final upgradeActionProvider = UpgradeActionProvider._();

/// Takes in what an older version left, on a start and after a restore, and
/// holds what somebody has yet to be told is gone.
final class UpgradeActionProvider
    extends $NotifierProvider<UpgradeAction, Set<RetiredFeature>> {
  /// Takes in what an older version left, on a start and after a restore, and
  /// holds what somebody has yet to be told is gone.
  UpgradeActionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'upgradeActionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$upgradeActionHash();

  @$internal
  @override
  UpgradeAction create() => UpgradeAction();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Set<RetiredFeature> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Set<RetiredFeature>>(value),
    );
  }
}

String _$upgradeActionHash() => r'e616fa655b9b052c9d56999ab8d3c614383accf8';

/// Takes in what an older version left, on a start and after a restore, and
/// holds what somebody has yet to be told is gone.

abstract class _$UpgradeAction extends $Notifier<Set<RetiredFeature>> {
  Set<RetiredFeature> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<Set<RetiredFeature>, Set<RetiredFeature>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<Set<RetiredFeature>, Set<RetiredFeature>>,
              Set<RetiredFeature>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}

/// Whether somebody is there to read, which holds up no start: one to the tray
/// waits for its window.

@ProviderFor(canTell)
final canTellProvider = CanTellProvider._();

/// Whether somebody is there to read, which holds up no start: one to the tray
/// waits for its window.

final class CanTellProvider extends $FunctionalProvider<bool, bool, bool>
    with $Provider<bool> {
  /// Whether somebody is there to read, which holds up no start: one to the tray
  /// waits for its window.
  CanTellProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'canTellProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$canTellHash();

  @$internal
  @override
  $ProviderElement<bool> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  bool create(Ref ref) {
    return canTell(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(bool value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<bool>(value),
    );
  }
}

String _$canTellHash() => r'13d25fbc0e9818f773bff9e70bb3b5a21687eabe';

// GENERATED CODE - DO NOT MODIFY BY HAND

part of '../panel_backup.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(panelPairingsKdf)
final panelPairingsKdfProvider = PanelPairingsKdfProvider._();

final class PanelPairingsKdfProvider
    extends
        $FunctionalProvider<
          PanelPairingsKdf,
          PanelPairingsKdf,
          PanelPairingsKdf
        >
    with $Provider<PanelPairingsKdf> {
  PanelPairingsKdfProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'panelPairingsKdfProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$panelPairingsKdfHash();

  @$internal
  @override
  $ProviderElement<PanelPairingsKdf> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  PanelPairingsKdf create(Ref ref) {
    return panelPairingsKdf(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PanelPairingsKdf value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PanelPairingsKdf>(value),
    );
  }
}

String _$panelPairingsKdfHash() => r'5940c88aabbf9f62d396c3cfde1fe738a5aaad21';

/// Backs up and restores paired servers; a restore never changes or removes
/// a server this computer already has, nor the secret stored for it.

@ProviderFor(PanelBackup)
final panelBackupProvider = PanelBackupProvider._();

/// Backs up and restores paired servers; a restore never changes or removes
/// a server this computer already has, nor the secret stored for it.
final class PanelBackupProvider extends $NotifierProvider<PanelBackup, void> {
  /// Backs up and restores paired servers; a restore never changes or removes
  /// a server this computer already has, nor the secret stored for it.
  PanelBackupProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'panelBackupProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$panelBackupHash();

  @$internal
  @override
  PanelBackup create() => PanelBackup();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$panelBackupHash() => r'dfd4f383c13829e5501cf0448a8866cac436f075';

/// Backs up and restores paired servers; a restore never changes or removes
/// a server this computer already has, nor the secret stored for it.

abstract class _$PanelBackup extends $Notifier<void> {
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

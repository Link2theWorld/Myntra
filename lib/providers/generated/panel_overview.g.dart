// GENERATED CODE - DO NOT MODIFY BY HAND

part of '../panel_overview.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Null from a panel too old to report on its host.

@ProviderFor(panelHostHealth)
final panelHostHealthProvider = PanelHostHealthFamily._();

/// Null from a panel too old to report on its host.

final class PanelHostHealthProvider
    extends
        $FunctionalProvider<
          AsyncValue<PanelHostHealth?>,
          PanelHostHealth?,
          FutureOr<PanelHostHealth?>
        >
    with $FutureModifier<PanelHostHealth?>, $FutureProvider<PanelHostHealth?> {
  /// Null from a panel too old to report on its host.
  PanelHostHealthProvider._({
    required PanelHostHealthFamily super.from,
    required String super.argument,
  }) : super(
         retry: _noRetry,
         name: r'panelHostHealthProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$panelHostHealthHash();

  @override
  String toString() {
    return r'panelHostHealthProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<PanelHostHealth?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<PanelHostHealth?> create(Ref ref) {
    final argument = this.argument as String;
    return panelHostHealth(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is PanelHostHealthProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$panelHostHealthHash() => r'74bef788a974d05c883b1b11562c54ed9ab722a1';

/// Null from a panel too old to report on its host.

final class PanelHostHealthFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<PanelHostHealth?>, String> {
  PanelHostHealthFamily._()
    : super(
        retry: _noRetry,
        name: r'panelHostHealthProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Null from a panel too old to report on its host.

  PanelHostHealthProvider call(String id) =>
      PanelHostHealthProvider._(argument: id, from: this);

  @override
  String toString() => r'panelHostHealthProvider';
}

/// Null until the panel first answers or fails to. A reload keeps the last
/// result, so a row never blinks while it is asked again.

@ProviderFor(panelServerCheck)
final panelServerCheckProvider = PanelServerCheckFamily._();

/// Null until the panel first answers or fails to. A reload keeps the last
/// result, so a row never blinks while it is asked again.

final class PanelServerCheckProvider
    extends
        $FunctionalProvider<
          PanelServerCheck?,
          PanelServerCheck?,
          PanelServerCheck?
        >
    with $Provider<PanelServerCheck?> {
  /// Null until the panel first answers or fails to. A reload keeps the last
  /// result, so a row never blinks while it is asked again.
  PanelServerCheckProvider._({
    required PanelServerCheckFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'panelServerCheckProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$panelServerCheckHash();

  @override
  String toString() {
    return r'panelServerCheckProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $ProviderElement<PanelServerCheck?> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  PanelServerCheck? create(Ref ref) {
    final argument = this.argument as String;
    return panelServerCheck(ref, argument);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(PanelServerCheck? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<PanelServerCheck?>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is PanelServerCheckProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$panelServerCheckHash() => r'a21f93c826e3e82a64a7e78fd3292c70997078fb';

/// Null until the panel first answers or fails to. A reload keeps the last
/// result, so a row never blinks while it is asked again.

final class PanelServerCheckFamily extends $Family
    with $FunctionalFamilyOverride<PanelServerCheck?, String> {
  PanelServerCheckFamily._()
    : super(
        retry: null,
        name: r'panelServerCheckProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Null until the panel first answers or fails to. A reload keeps the last
  /// result, so a row never blinks while it is asked again.

  PanelServerCheckProvider call(String id) =>
      PanelServerCheckProvider._(argument: id, from: this);

  @override
  String toString() => r'panelServerCheckProvider';
}

/// Counts only the servers that have answered or failed to.

@ProviderFor(panelServersSummary)
final panelServersSummaryProvider = PanelServersSummaryProvider._();

/// Counts only the servers that have answered or failed to.

final class PanelServersSummaryProvider
    extends
        $FunctionalProvider<
          ({int attention, int ok}),
          ({int attention, int ok}),
          ({int attention, int ok})
        >
    with $Provider<({int attention, int ok})> {
  /// Counts only the servers that have answered or failed to.
  PanelServersSummaryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'panelServersSummaryProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$panelServersSummaryHash();

  @$internal
  @override
  $ProviderElement<({int attention, int ok})> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  ({int attention, int ok}) create(Ref ref) {
    return panelServersSummary(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(({int attention, int ok}) value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<({int attention, int ok})>(value),
    );
  }
}

String _$panelServersSummaryHash() =>
    r'd48853b6c83dd79d471fc6b5ca245d72e7eae0f2';

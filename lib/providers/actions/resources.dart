part of '../action.dart';

@Riverpod(keepAlive: true)
class ResourcesAction extends _$ResourcesAction {
  var _autoUpdating = false;

  @override
  void build() {}

  Future<void> updateIconSet(IconSet iconSet, {bool direct = false}) {
    return _track(
      iconSet.updatingKey,
      () => ref
          .read(iconSetsActionProvider.notifier)
          .sync(iconSet, direct: direct),
    );
  }

  Future<void> updateRuleProvider(
    ClashProvider provider, {
    bool direct = false,
  }) {
    return _track(
      provider.updatingKey,
      () => ref
          .read(clashProvidersActionProvider.notifier)
          .putProvider(
            provider,
            previous: provider,
            refresh: true,
            direct: direct,
          ),
    );
  }

  Future<void> updateScript(Script script, {bool direct = false}) {
    return ref
        .read(scriptsActionProvider.notifier)
        .updateScript(script, direct: direct);
  }

  Future<void> _track(String key, Future<Object?> Function() task) async {
    final updatingKeys = ref.read(updatingKeysProvider.notifier);
    final operation = updatingKeys.start(key);
    try {
      await task();
    } finally {
      updatingKeys.stop(key, operation);
    }
  }

  Future<List<UpdatingMessage>> updateAll({bool direct = false}) async {
    final appLocalizations = currentAppLocalizations;
    final failures = <UpdatingMessage>[];
    Future<void> update(
      String key,
      String label,
      Future<void> Function() task,
    ) async {
      if (ref.read(updatingKeysProvider).contains(key)) {
        return;
      }
      try {
        await task();
      } catch (e) {
        failures.add(
          UpdatingMessage(
            label: label,
            message: userFacingErrorMessage(e, appLocalizations),
          ),
        );
      }
    }

    final (iconSets, scripts, providers, modules) = await (
      database.iconSetsDao.query().get(),
      database.scriptsDao.query().get(),
      database.clashProvidersDao.query().get(),
      database.mitmModulesDao.query().get(),
    ).wait;
    await Future.wait([
      for (final iconSet in iconSets)
        if (iconSet.isRemote)
          update(
            iconSet.updatingKey,
            iconSet.name,
            () => updateIconSet(iconSet, direct: direct),
          ),
      for (final provider in providers)
        if (provider.isRemote)
          update(
            provider.updatingKey,
            provider.label,
            () => updateRuleProvider(provider, direct: direct),
          ),
      for (final script in scripts)
        if (script.url != null)
          update(
            script.updatingKey,
            script.label,
            () => updateScript(script, direct: direct),
          ),
      for (final module in modules)
        if (rsFeature && module.isRemote)
          update(
            module.updatingKey,
            module.name,
            () => ref
                .read(mitmModulesActionProvider.notifier)
                .updateModule(module),
          ),
    ]);
    return failures;
  }

  bool get _hasNoRoute => FlClashHttpOverrides.noRouteFor(ref.read) != null;

  Future<void> autoUpdate() async {
    if (_autoUpdating || _hasNoRoute) {
      return;
    }
    _autoUpdating = true;
    try {
      bool isDue(DateTime? lastUpdateTime) =>
          lastUpdateTime?.add(defaultUpdateDuration).isBeforeNow ?? true;
      for (final iconSet in await database.iconSetsDao.query().get()) {
        if (_hasNoRoute) return;
        if (iconSet.isRemote && isDue(iconSet.lastUpdateTime)) {
          await _tryUpdate(iconSet.name, () => updateIconSet(iconSet));
        }
      }
      for (final script in await database.scriptsDao.query().get()) {
        if (_hasNoRoute) return;
        if (script.url != null && isDue(script.lastUpdateTime)) {
          await _tryUpdate(script.label, () => updateScript(script));
        }
      }
      for (final provider in await database.clashProvidersDao.query().get()) {
        if (_hasNoRoute ||
            ref.read(coreStatusProvider) != CoreStatus.connected) {
          break;
        }
        if (provider.isRemote &&
            isDue((await provider.fileInfo)?.lastModified)) {
          await _tryUpdate(provider.label, () => updateRuleProvider(provider));
        }
      }
    } finally {
      _autoUpdating = false;
    }
  }

  Future<void> _tryUpdate(String label, Future<void> Function() update) async {
    try {
      await update();
    } catch (e) {
      commonPrint.log(
        'auto update $label: ${compactError(e)}',
        logLevel: LogLevel.warning,
      );
    }
  }
}

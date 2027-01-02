part of '../action.dart';

@Riverpod(keepAlive: true)
class ClashProvidersAction extends _$ClashProvidersAction {
  @override
  void build() {}

  CoreController get _core => ref.read(coreHandlerProvider);

  /// Downloads [provider] again and has the current profile read it. A
  /// restore may have replaced the set meanwhile, whose file is then no one's.
  Future<void> refresh(ClashProvider provider) async {
    if (_noRouteOnPhone case final reason?) throw NoRouteException(reason);
    final info = await _compile(provider, download: true);
    final stored = (await database.clashProvidersDao.query().get())
        .where((item) => item.fileName == provider.fileName)
        .firstOrNull;
    if (stored == null) {
      await _clearCache(provider);
      return;
    }
    final next = stored.withInfo(info);
    if (next == stored) {
      await _reload(stored.label);
      return;
    }
    await database.clashProviders.put(next.toCompanion());
    await applyIfReferenced(ProviderKind.rule, {next.label}, force: true);
  }

  /// A phone's Core downloads by its rules, which may send it out directly.
  NoRoute? get _noRouteOnPhone =>
      _core.hostOwnsTun ? FlClashHttpOverrides.noRouteFor(ref.read) : null;

  Future<RuleSetInfo> _compile(
    ClashProvider provider, {
    required bool download,
  }) async {
    // Made here, or a Core running as root would create it as its own.
    await File(await provider.path).parent.create(recursive: true);
    final info = await _core.compileRuleSet(
      provider.fileName,
      url: download ? provider.url : '',
    );
    if (!provider.withInfo(info).isCompiled) {
      await File(await provider.compiledPath).safeDelete();
    }
    return info;
  }

  /// Backups leave remote sets out and older sets have no mrs yet.
  Future<ClashProvider> prepare(ClashProvider provider) async {
    if (await File(await provider.corePath).exists()) {
      return provider;
    }
    final download =
        provider.isRemote && !await File(await provider.path).exists();
    if (download && _noRouteOnPhone != null) return provider;
    try {
      final next = provider.withInfo(
        await _compile(provider, download: download),
      );
      if (next != provider) {
        await database.clashProviders.put(next.toCompanion());
      }
      return next;
    } catch (e) {
      commonPrint.log(
        'prepare rule set ${provider.label}: $e',
        logLevel: LogLevel.warning,
      );
      return provider;
    }
  }

  Future<List<Profile>> profilesReferencing(
    ProviderKind kind,
    String name,
  ) async {
    final ids = switch (kind) {
      ProviderKind.proxy => await database.proxyGroupsDao.profileIdsUsing(name),
      ProviderKind.rule => await database.rulesDao.profileIdsUsingRuleProvider(
        name,
      ),
    };
    return [
      for (final profile in ref.read(profilesProvider))
        if (ids.contains(profile.id) ||
            kind == ProviderKind.rule &&
                profile.type == ProfileType.custom &&
                profile.overrides.ruleSets.contains(name))
          profile,
    ];
  }

  Future<void> _clearCache(ClashProvider provider) async {
    await File(await provider.path).safeDelete();
    await File(await provider.compiledPath).safeDelete();
  }

  Future<bool> _currentUses(ProviderKind kind, Set<String> labels) async {
    final profile = ref.read(currentProfileProvider);
    if (profile == null || profile.type != ProfileType.custom) {
      return false;
    }
    return switch (kind) {
      ProviderKind.proxy =>
        (await database.proxyGroupsDao.query(profile.id).get()).any(
          (group) => group.use?.any(labels.contains) ?? false,
        ),
      ProviderKind.rule =>
        profile.overrides.ruleSets.any(labels.contains) ||
            (await database.rulesDao.queryProfileRules(profile.id).get()).any(
              (rule) => rule.ruleSets.any(labels.contains),
            ),
    };
  }

  /// [force] reapplies a provider whose content changed under the same path,
  /// which leaves the generated config unchanged.
  Future<void> applyIfReferenced(
    ProviderKind kind,
    Set<String> labels, {
    bool force = false,
  }) async {
    if (!await _currentUses(kind, labels)) {
      return;
    }
    ref
        .read(setupActionProvider.notifier)
        .applyProfileDebounce(silence: true, force: force);
  }

  /// A reapply would close every connection and reset the route.
  Future<void> _reload(String label) async {
    if (!await _currentUses(ProviderKind.rule, {label})) {
      return;
    }
    try {
      await _core.updateExternalProvider(label);
      return;
    } catch (error) {
      commonPrint.log(
        'reload $label failed: $error',
        logLevel: coreFailureLogLevel(error),
      );
    }
    ref
        .read(setupActionProvider.notifier)
        .applyProfileDebounce(silence: true, force: true);
  }
}

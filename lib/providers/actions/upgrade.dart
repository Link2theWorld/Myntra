part of '../action.dart';

/// Takes in what an older version left, on a start and after a restore, and
/// holds what somebody has yet to be told is gone.
@Riverpod(keepAlive: true)
class UpgradeAction extends _$UpgradeAction {
  @override
  Set<RetiredFeature> build() => const {};

  bool get _isMobile => !ref.read(coreHandlerProvider).isConcord;

  SiteRuleList get _list => ref.read(siteRuleListProvider.notifier);

  SiteRules get _rules => ref.read(siteRuleListProvider).rules;

  /// Has to be over before a config is made: without its rules a site could go
  /// elsewhere than it used to.
  Future<void> start() async {
    await _try('reading the site rules', _list.load);
    await _takeIn(_rules);
    await _try('looking for what is gone', () async {
      final (:pending, :seen) = await preferences.getRetiredFeatures();
      final known = pending.union(seen);
      final used = await _usedIn(
        ref.read(profilesProvider),
        mayHaveServers: !known.contains(RetiredFeature.servers),
      );
      if (!known.containsAll(used)) await preferences.addRetiredFeatures(used);
    });
    await _tell();
  }

  /// Comes once [data] is in the database.
  Future<void> restored(
    MigrationData data, {
    required bool isOverride,
    required bool hasSettings,
  }) async {
    final before = _rules;
    if (data.holdsRules) {
      final reading = switch (data.siteRules) {
        final text? => SiteRules.read(text),
        null => null,
      };
      await _takeIn(
        restoreSiteRules(
          before,
          backup: reading?.rules,
          older: {for (final rule in data.rules) rule.id},
          isOverride: isOverride,
        ),
        unread: data.unreadRules,
        lostBlock: reading?.lostBlock ?? data.siteRules != null,
      );
    }
    await _try('looking for what is gone', () async {
      await preferences.addRetiredFeatures({
        ...await _usedIn(
          data.profiles,
          mayHaveServers: data.customProxies.isNotEmpty,
        ),
        if (data.configMap case final settings? when hasSettings)
          ...retiredFeaturesIn(
            settings,
            upgradedFrom: null,
            isWindows: system.isWindows,
          ),
      }, again: true);
    });
    await _tell();
    if (ref.mounted && _rules != before) {
      ref
          .read(siteRuleStatesProvider.notifier)
          .forget(_rules.changedFrom(before).map((rule) => rule.id).toSet());
      ref
          .read(setupActionProvider.notifier)
          .applyProfileDebounce(silence: true);
    }
  }

  Future<void> confirm(Set<RetiredFeature> features) async {
    state = state.difference(features);
    await _try(
      'noting what was seen',
      () => preferences.addRetiredSeen(features),
    );
  }

  /// Notes what is news before it keeps the rules, which end its being news.
  Future<void> _takeIn(
    SiteRules rules, {
    Iterable<String> unread = const [],
    bool lostBlock = false,
  }) async {
    final carried = await _try(
      'taking in the older rules',
      () async => carryLegacyRules(
        rules,
        await database.rulesDao.legacyRules(),
        isMobile: _isMobile,
      ),
    );
    final known =
        carried?.rules ??
        withHeldScripts(rules, _scripted(ref.read(profilesProvider)));
    final taken = withUnreadRules(known, unread);
    final news = {
      ...?carried?.news,
      if (taken != known) RetiredFeature.rulesDropped,
    };
    if (news.isNotEmpty) {
      await _try(
        'noting what is gone',
        () => preferences.addRetiredFeatures(news, again: true),
      );
    }
    await _try(
      'keeping the site rules',
      () => _list.keep(taken, lostBlock: lostBlock),
    );
  }

  Future<Set<RetiredFeature>> _usedIn(
    Iterable<Profile> profiles, {
    required bool mayHaveServers,
  }) async => {
    if (_scripted(profiles).isNotEmpty) RetiredFeature.script,
    if (profiles.any((profile) => profile.type == ProfileType.custom))
      RetiredFeature.custom,
    if (mayHaveServers)
      if (await _try(
            'looking for servers',
            ref.read(profilesActionProvider.notifier).unlistedServers,
          )
          case final servers? when servers.isNotEmpty)
        RetiredFeature.servers,
  };

  Iterable<int> _scripted(Iterable<Profile> profiles) => [
    for (final profile in profiles)
      if (profile.type != ProfileType.custom && profile.scriptId != null)
        profile.id,
  ];

  Future<void> _tell() => _try('reading what is gone', () async {
    final (:pending, :seen) = await preferences.getRetiredFeatures();
    if (ref.mounted) state = pending.difference(seen);
  });

  /// Nothing here may keep the app from starting, or a restore from ending.
  Future<T?> _try<T>(String what, Future<T> Function() run) async {
    try {
      return await run();
    } catch (error) {
      commonPrint.log(
        '$what failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
      return null;
    }
  }
}

/// Whether somebody is there to read, which holds up no start: one to the tray
/// waits for its window.
@riverpod
bool canTell(Ref ref) =>
    ref.watch(initProvider) &&
    ref.watch(appVisibleProvider) &&
    !system.isUnattended;

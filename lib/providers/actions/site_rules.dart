part of '../action.dart';

/// Changes the rules for single sites and has a run go by them at once. Those
/// the Core does not take are taken back, and the run goes on as it was.
@Riverpod(keepAlive: true)
class SiteRulesAction extends _$SiteRulesAction {
  var _wanted = 0;
  Future<void>? _applying;

  @override
  void build() {}

  CoreController get _core => ref.read(coreHandlerProvider);

  SetupAction get _setup => ref.read(setupActionProvider.notifier);

  SiteRuleList get _list => ref.read(siteRuleListProvider.notifier);

  SiteRules get _rules => ref.read(siteRuleListProvider).rules;

  SiteRulesPhase get _phase => ref.read(siteRulesApplyingProvider);

  set _phase(SiteRulesPhase phase) =>
      ref.read(siteRulesApplyingProvider.notifier).value = phase;

  @visibleForTesting
  Future<void> get applied => _applying ?? Future.value();

  bool get _runs => ref.read(isStartProvider) || ref.read(runStartingProvider);

  /// [told] is said in a banner that takes the change back.
  void change(
    SiteRulesChange? Function(SiteRuleList list) make, {
    required String told,
  }) {
    final before = _rules;
    final made = make(_list);
    if (made == null) return;
    _follow(before);
    dialogs.showBanner(
      told,
      onTap: () => undo(made),
      action: currentAppLocalizations.undo,
    );
  }

  void undo(SiteRulesChange change) {
    final before = _rules;
    _list.undo(change);
    _follow(before);
  }

  void release(int profileId) {
    final before = _rules;
    _list.release(profileId);
    _follow(before);
  }

  void _follow(SiteRules before) {
    if (_rules == before) return;
    _wanted++;
    ref
        .read(siteRuleStatesProvider.notifier)
        .forget(_rules.changedFrom(before).map((rule) => rule.id).toSet());
    _applying ??= _applyWanted(before).whenComplete(() => _applying = null);
  }

  /// One at a time, with all that was changed meanwhile as one.
  Future<void> _applyWanted(SiteRules before) async {
    await null;
    var good = before;
    for (int? done; done != _wanted && ref.mounted;) {
      final wanted = done = _wanted;
      if (!_runs) {
        // A phone starts on what was last saved for it, whatever came since.
        if (!_core.isConcord) await _setup.tryProfile();
        continue;
      }
      final tried = _rules;
      final profileId = ref.read(currentProfileIdProvider);
      // Another profile is set up on its own, by the rules as they are then.
      bool isMoved() => profileId != ref.read(currentProfileIdProvider);

      final isTaken = await _isTaken();
      if (!ref.mounted) return;
      if (wanted != _wanted || isMoved() || !_runs) continue;
      if (!isTaken) {
        _takeBack(good, tried);
        _tell(currentAppLocalizations.siteRuleApplyFailed);
        continue;
      }

      _phase = SiteRulesPhase.trying;
      final isApplied = await _setup.tryProfile();
      if (!ref.mounted) return;
      if (_phase != SiteRulesPhase.trying) continue;
      if (isApplied) {
        _phase = SiteRulesPhase.none;
        await _startOver(tried.changedFrom(good));
        good = wanted == _wanted ? _rules : tried;
        continue;
      }

      final isTakenBack = !isMoved();
      if (isTakenBack) {
        _takeBack(good, _rules);
        done = _wanted;
      }
      final isBack = await _bringBack();
      if (!ref.mounted) return;
      if (_phase != SiteRulesPhase.trying) continue;
      // A run that is held is tried again, which Home tells of.
      final goesOn =
          isBack ||
          ref.read(isStartProvider) ||
          ref.read(recoveryActionProvider.notifier).active;
      _phase = goesOn ? SiteRulesPhase.none : SiteRulesPhase.stuck;
      if (!goesOn) {
        _tell(currentAppLocalizations.siteRuleApplyStuck);
      } else if (isTakenBack) {
        _tell(currentAppLocalizations.siteRuleApplyFailed);
      }
    }
  }

  void _takeBack(SiteRules good, SiteRules tried) =>
      _list.replace(_rules.undo(before: good, after: tried));

  void _tell(String failure) =>
      dialogs.showBanner(failure, level: BannerLevel.error);

  Future<bool> _isTaken() async {
    try {
      await _setup.checkProfile();
      return true;
    } catch (error) {
      _log('the site rules are refused', error);
      return false;
    }
  }

  Future<bool> _bringBack() async {
    if (ref.read(isStartProvider)) return _setup.tryProfile();
    try {
      return await _setup.setRunning(true) && ref.read(isStartProvider);
    } catch (error) {
      _log('bringing the run back failed', error);
      return false;
    }
  }

  /// A connection that is open stays the way it went, so those of the changed
  /// sites have to be made anew.
  Future<void> _startOver(List<SiteRule> changed) async {
    ref
        .read(siteRuleHitsProvider)
        .startOver(changed.map((rule) => rule.id).toSet());
    final appliedAt = DateTime.now();
    try {
      final old = await _core.getConnectionsWith(
        (connections) => [
          for (final connection in connections)
            if (connection.start.isBefore(appliedAt) &&
                changed.any((rule) => isForSiteOf(rule, connection)))
              connection.id,
        ],
      );
      await Future.wait(old.map(_core.closeConnection));
    } catch (error) {
      _log('closing connections failed', error);
    }
  }

  void _log(String what, Object error) => commonPrint.log(
    '$what: ${compactError(error)}',
    logLevel: LogLevel.warning,
  );
}

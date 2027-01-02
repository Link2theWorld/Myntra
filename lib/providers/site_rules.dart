import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/cidr.dart';
import 'package:fl_clash/common/mixin.dart';
import 'package:fl_clash/common/site_address.dart';
import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/common/site_rule_store.dart';
import 'package:fl_clash/common/system.dart';
import 'package:fl_clash/core/concord/china_geodata.dart';
import 'package:fl_clash/core/concord/rule_compat.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'config.dart';

part 'generated/site_rules.g.dart';

@Riverpod(keepAlive: true)
SiteRuleStore siteRuleKeeper(Ref ref) => siteRuleStore;

/// The rules, and what went wrong with their file.
@immutable
class SiteRulesState {
  const SiteRulesState({
    this.rules = const SiteRules(),
    this.damaged = false,
    this.lostBlock = false,
    this.notSaved = false,
  });

  final SiteRules rules;
  final bool damaged;
  final bool lostBlock;
  final bool notSaved;

  SiteRulesState _with({SiteRules? rules, bool? lostBlock, bool? notSaved}) =>
      SiteRulesState(
        rules: rules ?? this.rules,
        damaged: damaged,
        lostBlock: lostBlock ?? this.lostBlock,
        notSaved: notSaved ?? this.notSaved,
      );
}

/// What somebody did last, for them to take back.
class SiteRulesChange {
  const SiteRulesChange._(this._before, this._after);

  final SiteRules _before;
  final SiteRules _after;
}

/// A run that goes over to other rules may stop, and is [stuck] when neither
/// those nor the old ones bring it back. Its system proxy stays until then.
enum SiteRulesPhase { none, trying, stuck }

@Riverpod(keepAlive: true)
class SiteRulesApplying extends _$SiteRulesApplying
    with AutoDisposeNotifierMixin {
  @override
  SiteRulesPhase build() => SiteRulesPhase.none;
}

@Riverpod(keepAlive: true)
class SiteRuleList extends _$SiteRuleList {
  SiteRulesChange? _latest;

  @override
  SiteRulesState build() => const SiteRulesState();

  SiteRules get _rules => state.rules;

  Future<void> load() async {
    final kept = await ref.read(siteRuleKeeperProvider).load();
    if (ref.mounted) {
      state = SiteRulesState(
        rules: kept.rules,
        damaged: kept.damaged,
        lostBlock: kept.lostBlock,
      );
    }
  }

  /// Takes the place of the rule [instead] as well, which would count first.
  SiteRulesChange add(
    String site,
    SiteRoute to, {
    bool exact = false,
    SiteTarget? target,
    int? instead,
  }) => _change(
    _rules
        .remove({?instead})
        .put(
          SiteRule(
            id: _rules.nextId,
            site: site,
            exact: exact,
            to: to,
            target: target,
          ),
        ),
  );

  /// Null when the rule is gone.
  SiteRulesChange? choose(
    int id,
    SiteRoute to, {
    SiteTarget? target,
    bool? exact,
  }) => switch (_ruleBy(id)) {
    final rule? => _change(
      _rules.put(rule.chosen(to, target: target, exact: exact)),
    ),
    null => null,
  };

  /// Lets a rule of an older version count, as if somebody just made it.
  SiteRulesChange? confirm(int id) => switch (_ruleBy(id)) {
    final rule? => choose(id, rule.to, target: rule.target),
    null => null,
  };

  SiteRulesChange remove(Set<int> ids) => _change(_rules.remove(ids));

  /// Only what was done last can be taken back.
  void undo(SiteRulesChange change) {
    if (!identical(change, _latest)) {
      return;
    }
    _latest = null;
    replace(_rules.undo(before: change._before, after: change._after));
  }

  /// Lets a profile that had a script go by its own rules again.
  void release(int profileId) => replace(
    _rules.copyWith(
      scripts: [
        for (final script in _rules.scripts)
          script.profile == profileId
              ? HeldScript(profileId, released: true)
              : script,
      ],
    ),
  );

  void forgetProfile(int profileId) => replace(_rules.forgetProfile(profileId));

  void replace(SiteRules rules) => unawaited(_keep(rules));

  /// Takes [rules] that nobody here chose, which ends what could be undone.
  Future<void> keep(SiteRules rules, {bool lostBlock = false}) {
    _latest = null;
    if (lostBlock) state = state._with(lostBlock: true);
    return _keep(rules);
  }

  /// Tries again what could not be saved.
  Future<void> retrySaving() async {
    if (state.notSaved) {
      await _save();
    }
  }

  /// Keeps what a plan found out about the servers that are asked for.
  void learn(Map<int, SiteTarget> learned) => replace(
    _rules.copyWith(
      rules: [
        for (final rule in _rules.rules)
          switch (learned[rule.id]) {
            final target? when rule.to == SiteRoute.server => rule.copyWith(
              target: target,
            ),
            _ => rule,
          },
      ],
    ),
  );

  SiteRule? _ruleBy(int id) =>
      _rules.rules.firstWhereOrNull((rule) => rule.id == id);

  SiteRulesChange _change(SiteRules rules) {
    final change = SiteRulesChange._(_rules, rules);
    replace(rules);
    return _latest = change;
  }

  Future<void> _keep(SiteRules rules) async {
    if (rules == _rules) {
      return;
    }
    state = state._with(rules: rules);
    await _save();
  }

  Future<void> _save() async {
    final rules = _rules;
    final isSaved = await ref.read(siteRuleKeeperProvider).save(rules);
    if (ref.mounted && identical(rules, _rules) && state.notSaved == isSaved) {
      state = state._with(notSaved: !isSaved);
    }
  }
}

/// What became of each rule in the profile in use, by the last plan for it.
@Riverpod(keepAlive: true)
class SiteRuleStates extends _$SiteRuleStates {
  @override
  Map<int, SiteRuleState> build() => const {};

  void take(SitePlan plan) {
    if (!mapEquals(plan.states, state)) {
      state = plan.states;
    }
    if (plan.learned.isNotEmpty) {
      ref.read(siteRuleListProvider.notifier).learn(plan.learned);
    }
  }

  void forget(Iterable<int> ids) {
    if (ids.any(state.containsKey)) {
      state = {...state}..removeWhere((id, _) => ids.contains(id));
    }
  }
}

/// How many sites see the real address, and how many lost their server.
@riverpod
({int direct, int blocked}) siteRuleCounts(Ref ref) {
  final states = ref.watch(siteRuleStatesProvider);
  final rules = ref.watch(
    siteRuleListProvider.select((state) => state.rules.rules),
  );
  return (
    direct: rules
        .where(
          (rule) =>
              rule.to == SiteRoute.direct &&
              states[rule.id]?.status == SiteRuleStatus.active,
        )
        .length,
    blocked: rules.where((rule) => states[rule.id]?.blocked ?? false).length,
  );
}

/// How often a rule was met and where the last connection left from, which is
/// null for one that failed.
typedef SiteRuleHit = ({int count, String? leftBy});

@Riverpod(keepAlive: true)
SiteRuleHits siteRuleHits(Ref ref) {
  final hits = SiteRuleHits(isDesktop: system.isDesktop);
  ref.onDispose(hits.dispose);
  void follow() => hits.follow(
    ref.read(siteRuleListProvider).rules,
    ref.read(currentProfileIdProvider),
  );
  ref.listen(
    siteRuleListProvider.select((state) => state.rules),
    (_, _) => follow(),
  );
  ref.listen(currentProfileIdProvider, (_, _) => follow());
  follow();
  return hits;
}

/// Counts what meets the rules, by looking a host up rather than by going
/// through them all.
class SiteRuleHits extends ChangeNotifier {
  SiteRuleHits({required this.isDesktop});

  final bool isDesktop;
  final _hits = <int, SiteRuleHit>{};
  var _rules = <int, SiteRule>{};
  var _exact = <String, SiteRule>{};
  var _wide = <String, SiteRule>{};
  var _addresses = <SiteRule>[];

  SiteRuleHit? operator [](int id) => _hits[id];

  /// A rule that changed starts over.
  void follow(SiteRules rules, int? profileId) {
    final counted = rules.rules.where((rule) => rule.confirmed).toList();
    final previous = _rules;
    _rules = {for (final rule in counted) rule.id: rule};
    _hits.removeWhere(
      (id, _) => switch ((previous[id], _rules[id])) {
        (final old?, final rule?) => !old.isSameAs(rule),
        _ => true,
      },
    );
    final here = counted
        .where((rule) => profileId != null && rule.scope.holds(profileId))
        .sorted(_settleLast);
    final sites = here.whereNot((rule) => isSiteAddress(rule.site)).toList();
    _exact = {
      ...siteRulesByWww(sites),
      for (final rule in sites)
        if (rule.exact) rule.site: rule,
    };
    _wide = {
      for (final rule in sites)
        if (!rule.exact) rule.site: rule,
    };
    _addresses = here
        .where((rule) => isSiteAddress(rule.site))
        .sortedBy((rule) => -_prefixOf(rule.site));
    notifyListeners();
  }

  void startOver(Iterable<int> ids) {
    for (final id in ids) {
      _hits.remove(id);
    }
    notifyListeners();
  }

  SiteRule? ruleFor(TrackerInfo info) {
    final host = info.metadata.host.toLowerCase();
    if (host.isEmpty || isSiteAddress(host)) {
      return _ruleForAddress(host.isEmpty ? info.metadata.destinationIP : host);
    }
    for (var name = host; ; name = name.substring(name.indexOf('.') + 1)) {
      final rule = (name == host ? _exact[name] : null) ?? _wide[name];
      if (rule != null || !name.contains('.')) {
        return rule;
      }
    }
  }

  SiteRule? _ruleForAddress(String text) {
    final address = _addresses.isEmpty ? null : InternetAddress.tryParse(text);
    return address == null
        ? null
        : _addresses.firstWhereOrNull(
            (rule) => cidrHolds(_rangeOf(rule.site), address),
          );
  }

  void add(TrackerInfo info) {
    if (_rules.isEmpty) {
      return;
    }
    final rule = ruleFor(info);
    if (rule == null || rule.to == SiteRoute.direct && !_goesDirect(info)) {
      return;
    }
    _hits[rule.id] = (
      count: (_hits[rule.id]?.count ?? 0) + 1,
      leftBy: info.failure == null ? info.chains.firstOrNull : null,
    );
    notifyListeners();
  }

  /// Whether it is of the kind that a direct rule takes.
  bool _goesDirect(TrackerInfo info) =>
      info.metadata.network.toLowerCase() == 'tcp' &&
      const {'80', '443'}.contains(info.metadata.destinationPort) &&
      (!isDesktop || _browsers.hasMatch(info.metadata.process));
}

/// Of two rules for one site, the one that counts comes last.
int _settleLast(SiteRule a, SiteRule b) {
  final isOwn = (a.from == null ? 1 : 0) - (b.from == null ? 1 : 0);
  return isOwn != 0 ? isOwn : a.id - b.id;
}

String _rangeOf(String site) => site.contains('/') ? site : '$site/32';

int _prefixOf(String site) =>
    site.contains('/') ? int.parse(site.split('/').last) : 32;

bool isForSiteOf(SiteRule rule, TrackerInfo info) {
  final host = info.metadata.host.toLowerCase();
  if (!isSiteAddress(rule.site)) {
    return rule.exact
        ? host == rule.site || host == rule.www
        : isSiteUnder(host, rule.site);
  }
  final address = InternetAddress.tryParse(
    isSiteAddress(host) ? host : info.metadata.destinationIP,
  );
  return address != null && cidrHolds(_rangeOf(rule.site), address);
}

final _siteInLine = RegExp(
  r'(?<![\w-])(domain-?suffix|domain|ip-?cidr),([^(),\s]+)',
  caseSensitive: false,
);

/// The rule that [info] went by, for which a Core shows the line it was given.
SiteRule? siteRuleBehind(TrackerInfo info, SiteRules rules) {
  final line = _siteInLine.firstMatch('${info.rule},${info.rulePayload}');
  if (line == null) {
    return null;
  }
  final exact = line[1]!.toLowerCase() == 'domain';
  final site = line[2]!.toLowerCase().replaceFirst(RegExp(r'/32$'), '');
  return rules.rules.lastWhereOrNull(
        (rule) =>
            rule.confirmed &&
            rule.site == site &&
            (rule.exact == exact || isSiteAddress(site)),
      ) ??
      (exact
          ? siteRulesByWww(rules.rules.where((rule) => rule.confirmed))[site]
          : null);
}

final _browsers = RegExp(
  concordProgramPattern(concordBrowserProcesses),
  caseSensitive: false,
);

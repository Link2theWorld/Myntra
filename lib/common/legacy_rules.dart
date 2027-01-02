import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:fl_clash/common/retired_settings.dart';
import 'package:fl_clash/common/site_address.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:fl_clash/core/concord/rule_compat.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/clash_config.dart';
import 'package:fl_clash/models/site_rule.dart';

/// One without a [rule] can't be read, and [line] is what is left of it.
typedef LegacyRow = ({int id, int? profileId, Rule? rule, String line});

/// What a profile made of the rules: those it had switched [off], and the
/// servers it gave the exits that they name.
typedef LegacyProfile = ({
  int id,
  bool hasScript,
  Set<int> off,
  Map<String, String> exits,
});

class LegacyRules {
  /// In the order they were asked in, a profile's own before the global ones.
  final List<LegacyRow> rows;

  /// Those the rules counted in, which one filled in by hand was not.
  final List<LegacyProfile> profiles;

  final Set<int> profileIds;

  const LegacyRules({
    this.rows = const [],
    this.profiles = const [],
    this.profileIds = const {},
  });
}

typedef CarriedRules = ({SiteRules rules, Set<RetiredFeature> news});

/// Brings [old] over into [kept] as far as it changed since the last time.
/// What somebody changed or deleted here stays so, unless an older version
/// changed the same rule after that.
CarriedRules carryLegacyRules(
  SiteRules kept,
  LegacyRules old, {
  required bool isMobile,
}) {
  if (old.rows.isEmpty && old.profileIds.isEmpty) {
    return (rules: kept, news: const {});
  }
  final current = withHeldScripts(_withoutGone(kept, old.profileIds), [
    for (final profile in old.profiles)
      if (profile.hasScript) profile.id,
  ]);
  final known = {
    for (final MapEntry(:key, :value) in current.seen.entries)
      key: _withoutProfiles(value, old.profileIds),
  };
  final seen = _printsOf(old, isMobile: isMobile);
  if (const MapEquality<int, String>().equals(known, seen)) {
    return (rules: current, news: const {});
  }
  final converted = _Converter(old, isMobile: isMobile).convert();
  final merged = _Merger(current, known, seen).merge(converted);
  return (
    rules: merged,
    news: _newsIn(merged, current, {
      for (final id in seen.keys)
        if (known[id] != seen[id]) id,
    }, isMobile: isMobile),
  );
}

Map<RetiredFeature, int> carriedCounts(
  SiteRules rules, {
  required bool isMobile,
}) => {
  for (final MapEntry(:key, :value) in _told(rules, isMobile: isMobile).entries)
    if (value.isNotEmpty) key: value.length,
};

Map<RetiredFeature, List<int?>> _told(
  SiteRules rules, {
  required bool isMobile,
}) {
  final carried = rules.rules.where((rule) => rule.from != null);
  return {
    RetiredFeature.rulesMoved: [
      for (final rule in carried)
        if (rule.confirmed) rule.from,
    ],
    RetiredFeature.rulesConfirm: [
      for (final rule in carried)
        if (!rule.confirmed) rule.from,
    ],
    RetiredFeature.rulesDropped: [
      for (final rule in rules.dropped) rule.from,
      for (final rule in rules.frozen)
        if (!isMobile && concordRuleHead(rule.head) == null) rule.from,
    ],
  };
}

Set<RetiredFeature> _newsIn(
  SiteRules after,
  SiteRules before,
  Set<int> changed, {
  required bool isMobile,
}) {
  final told = _told(before, isMobile: isMobile);
  return {
    for (final MapEntry(:key, :value) in _told(
      after,
      isMobile: isMobile,
    ).entries)
      if (value.any((id) => changed.contains(id) || !told[key]!.contains(id)))
        key,
  };
}

SiteRules withUnreadRules(SiteRules rules, Iterable<String> lines) {
  final shown = {for (final rule in rules.dropped) rule.line};
  final id = rules.nextId;
  return rules.copyWith(
    dropped: [
      ...rules.dropped,
      for (final (index, line)
          in lines.map(_onOneLine).toSet().difference(shown).indexed)
        DroppedRule(id: id + index, line: line),
    ],
  );
}

SiteRules withHeldScripts(SiteRules rules, Iterable<int> profileIds) {
  final known = {for (final script in rules.scripts) script.profile};
  final missing = profileIds.toSet().difference(known);
  return missing.isEmpty
      ? rules
      : rules.copyWith(
          scripts: [...rules.scripts, ...missing.map(HeldScript.new)],
        );
}

/// An older version may have deleted a profile without knowing of the rules.
SiteRules _withoutGone(SiteRules rules, Set<int> profileIds) =>
    {
          for (final script in rules.scripts) script.profile,
          for (final (:scope, :target) in [
            for (final rule in rules.rules)
              (scope: rule.scope, target: rule.target),
            for (final rule in rules.frozen)
              (scope: rule.scope, target: rule.target),
          ]) ...[...scope.only, ...scope.except, ?target?.profile],
        }
        .difference(profileIds)
        .fold(rules, (rules, profileId) => rules.forgetProfile(profileId));

/// Stands for the order of the rules and for what they were brought over by.
const _whole = 0;
const _version = 1;

String _printOf(Object? value) =>
    '${sha256.convert(utf8.encode(jsonEncode(value)))}'.substring(0, 8);

Map<int, String> _printsOf(LegacyRules old, {required bool isMobile}) {
  if (old.rows.isEmpty) return const {};
  final profiles = old.profiles.sortedBy<num>((profile) => profile.id);
  return {
    _whole:
        '${_contextOf(isMobile)}-'
        '${_printOf([for (final row in old.rows) row.id])}',
    for (final row in old.rows)
      row.id: [
        _printOf([
          row.profileId,
          row.line,
          if (row.rule case final rule?) [rule.customExit, rule.src],
        ]),
        for (final profile in profiles)
          if (profile.off.contains(row.id))
            '${profile.id}:off'
          else if (row.rule case final rule?)
            if (_exitIn(rule, profile) case final exit?)
              '${profile.id}:${_printOf(exit)}',
      ].join(' '),
  };
}

String _contextOf(bool isMobile) => '$_version${isMobile ? 'm' : 'd'}';

String _withoutProfiles(String print, Set<int> profileIds) => [
  for (final (index, part) in print.split(' ').indexed)
    if (index == 0 || profileIds.contains(int.tryParse(part.split(':').first)))
      part,
].join(' ');

String? _exitIn(Rule rule, LegacyProfile? profile) {
  final exit = rule.customExit ? profile?.exits[rule.ruleTarget] : null;
  return exit == null || exit.trim().isEmpty ? null : exit;
}

String _onOneLine(String text) {
  final line = text.replaceAll(RegExp(r'[\r\n]+'), ' ').trim();
  return line.isEmpty ? '?' : line;
}

typedef _End = ({SiteRoute to, SiteTarget? target});

const _refusals = {'REJECT', 'REJECT-DROP'};

/// Ends that say to go on with the next rule, or mean one of the app's own.
const _noEnds = {'PASS', 'PASS-RULE', 'COMPATIBLE', 'GLOBAL'};

_End? _endOf(Rule rule, LegacyProfile? profile) {
  final name = _onOneLine(rule.ruleTarget!);
  final chosen = _onOneLine(_exitIn(rule, profile) ?? name);
  return switch (chosen) {
    'DIRECT' => (to: SiteRoute.direct, target: null),
    _ when _refusals.contains(chosen) => (to: SiteRoute.block, target: null),
    _ when _noEnds.contains(chosen) => null,
    _ => (
      to: SiteRoute.server,
      target: SiteTarget(chosen, or: chosen == name ? null : name),
    ),
  };
}

final _domainName = RegExp(r'^[\p{L}\p{M}\p{N}._-]+$', unicode: true);

/// As the Core compares it, in which a name with other letters is encoded.
String? _domainIn(String content) {
  final typed = content.toLowerCase();
  final host = parseSiteAddress(typed).host;
  return _domainName.hasMatch(typed) &&
          host.split('.').length == typed.split('.').length
      ? host
      : null;
}

class _OldRule {
  final int id;
  final int? owner;
  final Rule rule;
  final String head;
  final String tail;

  /// Null for one that names no site, or none the new rules can hold.
  final String? site;

  _OldRule._(
    this.id,
    this.owner,
    this.rule, {
    required this.head,
    required this.site,
  }) : tail = [
         if (rule.ruleAction.hasParams) ...[
           if (rule.src) 'src',
           if (rule.noResolve) 'no-resolve',
         ],
       ].join(',');

  bool get exact => rule.ruleAction == RuleAction.DOMAIN;

  /// Null for a rule that is broken, or that nothing can go by any more.
  static _OldRule? read(LegacyRow row, {required bool isMobile}) {
    final rule = row.rule;
    final action = rule?.ruleAction;
    final written = rule?.realContent?.trim() ?? '';
    if (rule == null ||
        (rule.ruleTarget ?? '').trim().isEmpty ||
        written.contains(',') && !action!.hasCommaPayload) {
      return null;
    }
    final domain = switch (action) {
      RuleAction.DOMAIN || RuleAction.DOMAIN_SUFFIX => _domainIn(written),
      _ => null,
    };
    final head = '${action!.value},${domain ?? written}';
    return !isRuleHead(head)
        ? null
        : _OldRule._(
            row.id,
            row.profileId,
            rule,
            head: head,
            site: _siteOf(rule, domain, isMobile: isMobile),
          );
  }

  /// A computer asked for what checks an identity before these rules, and it
  /// would come after them as a site.
  static String? _siteOf(Rule rule, String? domain, {required bool isMobile}) {
    final site =
        rule.ruleAction == RuleAction.IP_CIDR && rule.noResolve && !rule.src
        ? parseSiteAddress(rule.content!.trim()).host
        : domain;
    return site == null ||
            !isRuleSite(site) ||
            !isMobile && isConcordIdentityCheck(site)
        ? null
        : site;
  }

  bool countsIn(LegacyProfile? profile) =>
      (owner == null || owner == profile?.id) &&
      !(profile?.off.contains(id) ?? false);

  /// Whether one connection can be meant by both. Only sites tell.
  bool meets(_OldRule other) => switch ((site, other.site)) {
    (final own?, final others?)
        when !isSiteAddress(own) && !isSiteAddress(others) =>
      own == others ||
          !other.exact && isSiteUnder(own, others) ||
          !exact && isSiteUnder(others, own),
    _ => true,
  };

  /// Whether the new rules ask for it before [other], whatever the old order.
  bool comesBefore(_OldRule other) {
    final (own, others) = (site!, other.site!);
    final isAddress = isSiteAddress(own);
    if (isAddress != isSiteAddress(others)) return !isAddress;
    final (width, otherWidth) = (_widthOf(own), _widthOf(others));
    return width != otherWidth
        ? width > otherWidth
        : !isAddress && exact && !other.exact;
  }

  static int _widthOf(String site) => isSiteAddress(site)
      ? int.parse(site.contains('/') ? site.split('/').last : '32')
      : site.split('.').length;
}

class _Converter {
  final LegacyRules old;
  final bool isMobile;
  final _rules = <_OldRule>[];
  late final Set<int> _frozen = _findFrozen();

  _Converter(this.old, {required this.isMobile});

  SiteRules convert() {
    final dropped = <DroppedRule>[];
    for (final row in old.rows) {
      if (_OldRule.read(row, isMobile: isMobile) case final rule?) {
        _rules.add(rule);
      } else {
        dropped.add(_drop(row.id, row.line));
      }
    }
    final rules = <SiteRule>[];
    final frozen = <FrozenRule>[];
    for (final rule in _rules) {
      final ends = _endsOf(rule);
      if (ends.isEmpty && _isInUse(rule)) {
        dropped.add(_drop(rule.id, rule.rule.rawValue));
      }
      for (final MapEntry(key: end, value: scope) in ends.entries) {
        final isDirect = end.to == SiteRoute.direct;
        if (isDirect && !_mayAskForDirect(rule)) {
          dropped.add(
            _drop(
              rule.id,
              [
                rule.head,
                'DIRECT',
                if (rule.tail.isNotEmpty) rule.tail,
              ].join(','),
            ),
          );
        } else if (!isDirect && _frozen.contains(rule.id)) {
          frozen.add(
            FrozenRule(
              id: 0,
              head: rule.head,
              tail: rule.tail,
              to: end.to,
              target: end.target,
              scope: scope,
              from: rule.id,
            ),
          );
        } else {
          rules.add(
            SiteRule(
              id: 0,
              site: rule.site!,
              exact: rule.exact,
              to: end.to,
              target: end.target,
              scope: scope,
              from: rule.id,
              confirmed: !isDirect && !_isSafeguarded(rule),
            ),
          );
        }
      }
    }
    return SiteRules(rules: rules, frozen: frozen, dropped: dropped);
  }

  DroppedRule _drop(int from, String line) =>
      DroppedRule(id: 0, line: _onOneLine(line), from: from);

  bool _isInUse(_OldRule rule) =>
      rule.owner == null || old.profiles.any(rule.countsIn);

  bool _mayAskForDirect(_OldRule rule) => switch (rule.site) {
    final site? => directRefusalOf(site, exact: rule.exact) == null,
    null => false,
  };

  /// A phone asked for these sites before the rules, which then never counted.
  bool _isSafeguarded(_OldRule rule) => switch (rule.site) {
    final site? when isMobile => concordSafeguardedDomains.any(
      (domain) => isSiteUnder(site, domain),
    ),
    _ => false,
  };

  /// A profile added later goes by what a global rule says on its own.
  Map<_End, SiteScope> _endsOf(_OldRule rule) {
    if (rule.owner case final owner?) {
      final profile = old.profiles.firstWhereOrNull((it) => it.id == owner);
      final end = rule.countsIn(profile) ? _endOf(rule.rule, profile) : null;
      return {
        ?end: SiteScope.only({owner}),
      };
    }
    final usual = _endOf(rule.rule, null);
    final others = <int>{};
    final only = <_End, Set<int>>{};
    for (final profile in old.profiles) {
      final end = rule.countsIn(profile) ? _endOf(rule.rule, profile) : null;
      if (end != usual) {
        others.add(profile.id);
        if (end != null) only.putIfAbsent(end, () => {}).add(profile.id);
      }
    }
    return {
      ?usual: SiteScope.except(others),
      for (final MapEntry(key: end, value: ids) in only.entries)
        end: SiteScope.only(ids),
    };
  }

  /// The new rules ask for the narrower site first, and for what names no site
  /// last. A rule that would then win over an older one it lost to is kept as
  /// it was, behind them.
  Set<int> _findFrozen() {
    final frozen = {
      for (final rule in _rules)
        if (rule.site == null) rule.id,
    };
    final walks = [
      for (final profile in [...old.profiles, null])
        [
          for (final rule in _rules)
            if (rule.countsIn(profile) && !_isSafeguarded(rule))
              if (_endOf(rule.rule, profile) case final end?
                  when end.to != SiteRoute.direct)
                (rule: rule, end: end),
        ],
    ];
    for (var found = -1; found < frozen.length;) {
      found = frozen.length;
      for (final walk in walks) {
        for (final (index, (:rule, :end)) in walk.indexed) {
          if (!frozen.contains(rule.id) &&
              walk
                  .take(index)
                  .any(
                    (earlier) =>
                        earlier.end != end &&
                        earlier.rule.meets(rule) &&
                        (frozen.contains(earlier.rule.id) ||
                            !earlier.rule.comesBefore(rule)),
                  )) {
            frozen.add(rule.id);
          }
        }
      }
    }
    return frozen;
  }
}

class _Merger {
  final SiteRules current;
  final Map<int, String> known;
  final Map<int, String> seen;
  final _targets = <int, List<(SiteScope, SiteTarget)>>{};
  final _left = <int, Set<SiteScope?>>{};
  late int _nextId;

  _Merger(this.current, this.known, this.seen);

  SiteRules merge(SiteRules converted) {
    for (final (from, scope, target) in [
      for (final rule in current.rules) (rule.from, rule.scope, rule.target),
      for (final rule in current.frozen) (rule.from, rule.scope, rule.target),
      for (final rule in current.dropped) (rule.from, null, null),
    ]) {
      if (from == null) continue;
      _left.putIfAbsent(from, () => {}).add(scope);
      if (target != null) {
        _targets.putIfAbsent(from, () => []).add((scope!, target));
      }
    }
    final own = current.copyWith(
      rules: [
        for (final rule in current.rules)
          if (rule.from == null) rule,
      ],
      frozen: [
        for (final rule in current.frozen)
          if (rule.from == null) rule,
      ],
      dropped: [
        for (final rule in current.dropped)
          if (rule.from == null) rule,
      ],
      seen: seen,
    );
    _nextId = own.nextId;
    return own.copyWith(
      rules: [
        ...own.rules,
        for (final rule in converted.rules)
          if (_isLeft(rule.from!, rule.scope) &&
              !own.rules.any(
                (other) =>
                    other.isSameSite(rule) && other.scope.covers(rule.scope),
              ))
            rule.copyWith(id: _nextId++, target: _targetOf(rule)),
      ],
      frozen: [
        ...own.frozen,
        for (final rule in converted.frozen)
          if (_isLeft(rule.from!, rule.scope))
            rule.copyWith(
              id: _nextId++,
              target: _carried(rule.target, rule.from!, rule.scope),
            ),
      ],
      dropped: [
        ...own.dropped,
        for (final rule in converted.dropped)
          if (_isLeft(rule.from!, null))
            DroppedRule(id: _nextId++, line: rule.line, from: rule.from),
      ],
    );
  }

  SiteTarget? _targetOf(SiteRule rule) =>
      _carried(rule.target, rule.from!, rule.scope);

  bool _isSame(int from) => known[from] == seen[from];

  /// Whether nobody deleted it here. On another kind of device one entry may
  /// have become another.
  bool _isLeft(int from, SiteScope? scope) {
    if (!_isSame(from)) return true;
    final left = _left[from] ?? const {};
    return _context(known) == _context(seen)
        ? left.contains(scope)
        : left.isNotEmpty;
  }

  String? _context(Map<int, String> prints) => prints[_whole]?.split('-').first;

  /// What was found out about the server: where it is, and that it goes by
  /// another name since.
  SiteTarget? _carried(SiteTarget? target, int from, SiteScope scope) =>
      target == null
      ? null
      : _targets[from]
                ?.firstWhereOrNull(
                  (entry) =>
                      entry.$2.or == target.or &&
                      (entry.$2.name == target.name ||
                          _isSame(from) && entry.$1 == scope),
                )
                ?.$2 ??
            target;
}

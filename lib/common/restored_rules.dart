import 'package:collection/collection.dart';
import 'package:fl_clash/models/site_rule.dart';

/// The [older] rules are those of a [backup] from before there were any for
/// sites, which `carryLegacyRules` brings over next.
SiteRules restoreSiteRules(
  SiteRules current, {
  required SiteRules? backup,
  required Set<int> older,
  required bool isOverride,
}) => switch (backup) {
  _ when isOverride => backup ?? const SiteRules(),
  final backup? => _merge(current, backup),
  null => _without(current, older),
};

SiteRules _without(SiteRules rules, Set<int> older) => rules.copyWith(
  rules: rules.rules.whereNot((rule) => older.contains(rule.from)).toList(),
  frozen: rules.frozen.whereNot((rule) => older.contains(rule.from)).toList(),
  dropped: rules.dropped.whereNot((rule) => older.contains(rule.from)).toList(),
  seen: {...rules.seen}..removeWhere((id, _) => older.contains(id)),
);

SiteRules _merge(SiteRules current, SiteRules backup) {
  final older = {
    for (final rule in current.rules) ?rule.from,
    for (final rule in current.frozen) ?rule.from,
    for (final rule in current.dropped) ?rule.from,
  };
  final lines = {
    for (final rule in current.dropped)
      if (rule.from == null) rule.line,
  };
  final held = {for (final script in current.scripts) script.profile};
  var id = current.nextId;
  final restored = [
    for (final rule in backup.rules)
      if (!older.contains(rule.from))
        if (_left(rule, current) case final scope?)
          rule.copyWith(id: id++, scope: scope),
  ];
  return current.copyWith(
    rules: [
      ...restored,
      for (final rule in current.rules)
        if (rule.confirmed || !restored.any((other) => _settles(other, rule)))
          rule.copyWith(id: id++),
    ],
    frozen: [
      ...current.frozen,
      for (final rule in backup.frozen)
        if (rule.from == null
            ? !current.frozen.any((other) => _isSame(other, rule))
            : !older.contains(rule.from))
          rule.copyWith(id: id++),
    ],
    dropped: [
      ...current.dropped,
      for (final rule in backup.dropped)
        if (rule.from == null
            ? !lines.contains(rule.line)
            : !older.contains(rule.from))
          DroppedRule(id: id++, line: rule.line, from: rule.from),
    ],
    scripts: [
      ...current.scripts,
      for (final script in backup.scripts)
        if (!held.contains(script.profile)) script,
    ],
    seen: {...backup.seen, ...current.seen},
  );
}

bool _isSame(FrozenRule a, FrozenRule b) =>
    a.copyWith(id: 0) == b.copyWith(id: 0);

bool _settles(SiteRule other, SiteRule rule) =>
    other.confirmed && other.isSameSite(rule) && other.scope.covers(rule.scope);

/// Where nothing here speaks for the site of [rule]. Its scope tells one of an
/// older version apart, so that it is left whole or not at all.
SiteScope? _left(SiteRule rule, SiteRules current) {
  SiteScope? scope = rule.scope;
  for (final other in current.rules) {
    if (scope == null) break;
    if (!other.isSameSite(rule) || rule.confirmed && !other.confirmed) continue;
    scope = scope.minus(other.scope);
  }
  return scope == null || rule.from == null ? scope : rule.scope;
}

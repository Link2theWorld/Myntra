import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/site_address.dart';
import 'package:flutter/foundation.dart' show immutable;

const siteRulesFormat = 1;

enum SiteRoute { server, home, direct, block }

@immutable
abstract class _Stored {
  const _Stored();

  Map<String, Object?> toJson();

  @override
  bool operator ==(Object other) =>
      other is _Stored &&
      other.runtimeType == runtimeType &&
      const DeepCollectionEquality().equals(other.toJson(), toJson());

  @override
  int get hashCode => const DeepCollectionEquality().hash(toJson());

  @override
  String toString() => '$runtimeType${jsonEncode(toJson())}';
}

/// A server or group by name.
class SiteTarget extends _Stored {
  final String name;

  /// Looked for when [name] is missing.
  final String? or;

  /// Where it was found first. Null for one that never was, whose absence
  /// then blocks nothing.
  final int? profile;

  /// Tells a renamed server by what it is: `type|address|port`.
  final String? print;

  const SiteTarget(this.name, {this.or, this.profile, this.print});

  SiteTarget._read(Map<String, Object?> json)
    : name = json.text('name'),
      or = json.optional('or'),
      profile = json.optional('profile'),
      print = json.optional('print');

  @override
  Map<String, Object?> toJson() => {
    'name': name,
    'or': ?or,
    'profile': ?profile,
    'print': ?print,
  };
}

/// The profiles a rule counts in: all of them, [only] some, or all [except]
/// some.
class SiteScope extends _Stored {
  final Set<int> only;
  final Set<int> except;

  const SiteScope.all() : only = const {}, except = const {};

  const SiteScope.only(this.only) : except = const {};

  const SiteScope.except(this.except) : only = const {};

  SiteScope._read(Map<String, Object?> json)
    : only = json.profiles('only'),
      except = json.profiles('except') {
    if (only.isNotEmpty && except.isNotEmpty) {
      throw const FormatException('both only and except');
    }
  }

  bool holds(int profileId) =>
      only.isEmpty ? !except.contains(profileId) : only.contains(profileId);

  bool covers(SiteScope other) => other.only.isNotEmpty
      ? other.only.every(holds)
      : only.isEmpty && other.except.containsAll(except);

  /// Null when no profile is left.
  SiteScope? without(int profileId) => switch (this) {
    SiteScope(:final only) when only.isNotEmpty =>
      only.length == 1 && only.contains(profileId)
          ? null
          : SiteScope.only({...only}..remove(profileId)),
    _ => SiteScope.except({...except}..remove(profileId)),
  };

  /// Null when [other] covers it.
  SiteScope? minus(SiteScope other) {
    if (other.covers(this)) return null;
    if (only.isNotEmpty) {
      return SiteScope.only(only.whereNot(other.holds).toSet());
    }
    return other.only.isNotEmpty
        ? SiteScope.except({...except, ...other.only})
        : SiteScope.only(other.except.difference(except));
  }

  @override
  Map<String, Object?> toJson() => {
    if (only.isNotEmpty) 'only': only.toList(),
    if (except.isNotEmpty) 'except': except.toList(),
  };
}

class SiteRule extends _Stored {
  final int id;
  final String site;

  /// Leaves the sites under [site] alone.
  final bool exact;
  final SiteRoute to;
  final SiteTarget? target;
  final SiteScope scope;

  /// The rule of an older version it was made from, until somebody changes it.
  final int? from;

  /// A rule that is not counts for nothing.
  final bool confirmed;

  const SiteRule({
    required this.id,
    required this.site,
    required this.to,
    this.exact = false,
    this.target,
    this.scope = const SiteScope.all(),
    this.from,
    this.confirmed = true,
  }) : assert((to == SiteRoute.server) == (target != null));

  SiteRule._read(Map<String, Object?> json)
    : id = json.id,
      site = json.text('site'),
      exact = json.flag('exact'),
      to = json.route,
      target = json.target,
      scope = SiteScope._read(json),
      from = json.optional('from'),
      confirmed = json.flag('confirmed', otherwise: true) {
    if (!isRuleSite(site)) {
      throw const FormatException('not a site');
    }
  }

  /// Goes along with a bare domain that somebody named alone. A rule of an older
  /// version keeps to the one name.
  String? get www => exact && from == null ? wwwOf(site) : null;

  bool isSameSite(SiteRule other) =>
      other.site == site && (other.exact == exact || isSiteAddress(site));

  bool isSameAs(SiteRule other) =>
      isSameSite(other) &&
      other.to == to &&
      other.target?.name == target?.name &&
      other.scope == scope &&
      other.confirmed == confirmed;

  SiteRule copyWith({int? id, SiteTarget? target, SiteScope? scope}) =>
      SiteRule(
        id: id ?? this.id,
        site: site,
        exact: exact,
        to: to,
        target: target ?? this.target,
        scope: scope ?? this.scope,
        from: from,
        confirmed: confirmed,
      );

  /// What becomes of it once somebody chose [to] for it, or agreed to it.
  SiteRule chosen(SiteRoute to, {SiteTarget? target, bool? exact}) => SiteRule(
    id: id,
    site: site,
    exact: exact ?? this.exact,
    to: to,
    target: target,
    scope: scope,
  );

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'site': site,
    if (exact) 'exact': true,
    'to': to.name,
    'target': ?target?.toJson(),
    ...scope.toJson(),
    'from': ?from,
    if (!confirmed) 'confirmed': false,
  };
}

/// The [SiteRule.www] of those that no other of [rules] is for.
Map<String, SiteRule> siteRulesByWww(Iterable<SiteRule> rules) {
  final named = {for (final rule in rules) rule.site};
  return {
    for (final rule in rules)
      if (rule.www case final www? when !named.contains(www)) www: rule,
  };
}

/// A rule of an older version that names no site, kept as it was: [head] and
/// [tail] stand around the name of where it goes.
class FrozenRule extends _Stored {
  final int id;
  final String head;
  final String tail;
  final SiteRoute to;
  final SiteTarget? target;
  final SiteScope scope;
  final int? from;

  const FrozenRule({
    required this.id,
    required this.head,
    required this.to,
    this.tail = '',
    this.target,
    this.scope = const SiteScope.all(),
    this.from,
  }) : assert((to == SiteRoute.server) == (target != null)),
       assert(to != SiteRoute.direct);

  FrozenRule._read(Map<String, Object?> json)
    : id = json.id,
      head = json.text('head'),
      tail = json.optional('tail') ?? '',
      to = json.route,
      target = json.target,
      scope = SiteScope._read(json),
      from = json.optional('from') {
    if (to == SiteRoute.direct) {
      throw const FormatException('frozen to go direct');
    }
  }

  FrozenRule copyWith({int? id, SiteTarget? target, SiteScope? scope}) =>
      FrozenRule(
        id: id ?? this.id,
        head: head,
        tail: tail,
        to: to,
        target: target ?? this.target,
        scope: scope ?? this.scope,
        from: from,
      );

  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'head': head,
    if (tail.isNotEmpty) 'tail': tail,
    'to': to.name,
    'target': ?target?.toJson(),
    ...scope.toJson(),
    'from': ?from,
  };
}

/// A rule of an older version that nothing came of, shown as it was written.
class DroppedRule extends _Stored {
  final int id;
  final String line;
  final int? from;

  const DroppedRule({required this.id, required this.line, this.from});

  DroppedRule._read(Map<String, Object?> json)
    : id = json.id,
      line = json.text('line'),
      from = json.optional('from');

  @override
  Map<String, Object?> toJson() => {'id': id, 'line': line, 'from': ?from};
}

/// A profile whose script is gone, so that its own rules wait to be
/// [released].
class HeldScript extends _Stored {
  final int profile;
  final bool released;

  const HeldScript(this.profile, {this.released = false});

  HeldScript._read(Map<String, Object?> json)
    : profile = json.required('profile'),
      released = json['released'] == true;

  @override
  Map<String, Object?> toJson() => {'profile': profile, 'released': released};
}

/// What a text held, and why some of it is [unread]. [lostBlock] when one of
/// those may have blocked.
typedef SiteRulesReading = ({
  SiteRules rules,
  List<String> unread,
  bool lostBlock,
});

class SiteRules extends _Stored {
  final List<SiteRule> rules;
  final List<FrozenRule> frozen;
  final List<DroppedRule> dropped;
  final List<HeldScript> scripts;

  /// What each rule of an older version was when it was brought over.
  final Map<int, String> seen;

  const SiteRules({
    this.rules = const [],
    this.frozen = const [],
    this.dropped = const [],
    this.scripts = const [],
    this.seen = const {},
  });

  /// Null for a [text] that is broken or from a newer version.
  static SiteRulesReading? read(String text) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (json is! Map<String, Object?> || json['format'] != siteRulesFormat) {
      return null;
    }
    final lists = [
      for (final key in ['rules', 'frozen', 'dropped', 'scripts'])
        json[key] ?? const <Object?>[],
    ];
    final seen = json['seen'] ?? const <String, Object?>{};
    if (lists.any((list) => list is! List) || seen is! Map<String, Object?>) {
      return null;
    }
    final reader = _Reader({
      for (final MapEntry(:key, :value) in seen.entries)
        if (int.tryParse(key) case final id? when value is String) id: value,
    });
    final [rules, frozen, dropped, scripts] = lists.cast<List<Object?>>();
    final read = SiteRules(
      rules: reader.readAll(rules, SiteRule._read, (rule) => rule.id),
      frozen: reader.readAll(frozen, FrozenRule._read, (rule) => rule.id),
      dropped: reader.readAll(dropped, DroppedRule._read, (rule) => rule.id),
      scripts: reader.readAll(scripts, HeldScript._read),
      seen: reader.seen,
    );
    return (rules: read, unread: reader.unread, lostBlock: reader.lostBlock);
  }

  bool get isEmpty => this == const SiteRules();

  int get nextId =>
      [
        0,
        ...rules.map((rule) => rule.id),
        ...frozen.map((rule) => rule.id),
        ...dropped.map((rule) => rule.id),
      ].max +
      1;

  SiteRules copyWith({
    List<SiteRule>? rules,
    List<FrozenRule>? frozen,
    List<DroppedRule>? dropped,
    List<HeldScript>? scripts,
    Map<int, String>? seen,
  }) => SiteRules(
    rules: rules ?? this.rules,
    frozen: frozen ?? this.frozen,
    dropped: dropped ?? this.dropped,
    scripts: scripts ?? this.scripts,
    seen: seen ?? this.seen,
  );

  Iterable<SiteRule> inProfile(int? profileId) =>
      rules.where((rule) => profileId == null || rule.scope.holds(profileId));

  /// Adds [rule] as the newest for its site, in place of those it overrules.
  SiteRules put(SiteRule rule) {
    final left = [
      for (final other in rules)
        if (other.id != rule.id &&
            !(other.isSameSite(rule) && rule.scope.covers(other.scope)))
          other,
    ];
    final isOlder = left.any(
      (other) => other.isSameSite(rule) && other.id > rule.id,
    );
    return copyWith(
      rules: [
        ...left,
        isOlder ? rule.copyWith(id: nextId) : rule,
      ].sortedBy((rule) => rule.id),
    );
  }

  SiteRules remove(Set<int> ids) => copyWith(
    rules: rules.whereNot((rule) => ids.contains(rule.id)).toList(),
    frozen: frozen.whereNot((rule) => ids.contains(rule.id)).toList(),
    dropped: dropped.whereNot((rule) => ids.contains(rule.id)).toList(),
  );

  /// Takes back what made [after] of [before], whatever else came since.
  SiteRules undo({required SiteRules before, required SiteRules after}) {
    List<T> undone<T>(List<T> Function(SiteRules) listOf, int Function(T) id) {
      final old = {for (final entry in listOf(before)) id(entry): entry};
      final made = {for (final entry in listOf(after)) id(entry): entry};
      final changed = {
        ...old.keys,
        ...made.keys,
      }.where((id) => old[id] != made[id]).toSet();
      return [
        ...listOf(this).whereNot((entry) => changed.contains(id(entry))),
        ...listOf(before).where((entry) => changed.contains(id(entry))),
      ].sortedBy<num>(id);
    }

    return copyWith(
      rules: undone((rules) => rules.rules, (rule) => rule.id),
      frozen: undone((rules) => rules.frozen, (rule) => rule.id),
      dropped: undone((rules) => rules.dropped, (rule) => rule.id),
      scripts: undone((rules) => rules.scripts, (script) => script.profile),
    );
  }

  /// Those that differ from [older], as they are here and as they were there.
  List<SiteRule> changedFrom(SiteRules older) {
    Iterable<SiteRule> missing(SiteRules from, SiteRules to) {
      final known = {for (final rule in from.rules) rule.id: rule};
      return to.rules.whereNot(
        (rule) => known[rule.id]?.isSameAs(rule) ?? false,
      );
    }

    return [...missing(this, older), ...missing(older, this)];
  }

  /// Leaves out every mention of a profile that was deleted. A server of it
  /// then counts as never found, so that its rules follow Home.
  SiteRules forgetProfile(int profileId) {
    SiteTarget? forget(SiteTarget? target) => target?.profile == profileId
        ? SiteTarget(target!.name, or: target.or, print: target.print)
        : target;
    return copyWith(
      rules: [
        for (final rule in rules)
          if (rule.scope.without(profileId) case final scope?)
            rule.copyWith(target: forget(rule.target), scope: scope),
      ],
      frozen: [
        for (final rule in frozen)
          if (rule.scope.without(profileId) case final scope?)
            rule.copyWith(target: forget(rule.target), scope: scope),
      ],
      scripts: [
        for (final script in scripts)
          if (script.profile != profileId) script,
      ],
    );
  }

  String encode() => jsonEncode(toJson());

  @override
  Map<String, Object?> toJson() => {
    'format': siteRulesFormat,
    'rules': [for (final rule in rules) rule.toJson()],
    if (frozen.isNotEmpty) 'frozen': [for (final rule in frozen) rule.toJson()],
    if (dropped.isNotEmpty)
      'dropped': [for (final rule in dropped) rule.toJson()],
    if (scripts.isNotEmpty)
      'scripts': [for (final script in scripts) script.toJson()],
    if (seen.isNotEmpty)
      'seen': {
        for (final MapEntry(:key, :value) in seen.entries) '$key': value,
      },
  };
}

class _Reader {
  Map<int, String> seen;
  final unread = <String>[];
  var lostBlock = false;
  final _ids = <int>{};

  _Reader(this.seen);

  List<T> readAll<T>(
    List<Object?> entries,
    T Function(Map<String, Object?> json) read, [
    int Function(T entry)? idOf,
  ]) {
    final found = <T>[];
    for (final entry in entries) {
      try {
        if (entry is! Map<String, Object?>) {
          throw const FormatException('not an entry');
        }
        final value = read(entry);
        if (idOf != null && !_ids.add(idOf(value))) {
          throw const FormatException('number in use');
        }
        found.add(value);
      } on FormatException catch (error) {
        unread.add(error.message);
        _lose(entry);
      }
    }
    return found;
  }

  /// Without its print the older version's rule is brought over again.
  void _lose(Object? entry) {
    final json = entry is Map<String, Object?> ? entry : null;
    final to = json?['to'];
    lostBlock |=
        json == null ||
        to == SiteRoute.block.name ||
        !SiteRoute.values.any((route) => route.name == to) &&
            (json.containsKey('site') || json.containsKey('head'));
    final from = json?['from'];
    if (json == null || from != null && from is! int) {
      seen = const {};
    } else if (from is int) {
      seen = {...seen}..remove(from);
    }
  }
}

extension on Map<String, Object?> {
  T required<T extends Object>(String key) => optional<T>(key) ?? _fail(key);

  T? optional<T extends Object>(String key) => switch (this[key]) {
    null => null,
    final T value => value,
    _ => _fail(key),
  };

  String text(String key) {
    final value = required<String>(key);
    return value.isEmpty || value.contains(RegExp(r'[\r\n]'))
        ? _fail(key)
        : value;
  }

  bool flag(String key, {bool otherwise = false}) =>
      optional<bool>(key) ?? otherwise;

  int get id => switch (required<int>('id')) {
    final id when id > 0 => id,
    _ => _fail('id'),
  };

  SiteRoute get route =>
      SiteRoute.values.asNameMap()[this['to']] ?? _fail('to');

  SiteTarget? get target => route == SiteRoute.server
      ? SiteTarget._read(required<Map<String, Object?>>('target'))
      : null;

  Set<int> profiles(String key) {
    final ids = optional<List<Object?>>(key);
    if (ids == null) {
      return const {};
    }
    return ids.isEmpty || ids.any((id) => id is! int)
        ? _fail(key)
        : ids.cast<int>().toSet();
  }

  Never _fail(String key) => throw FormatException('no usable $key');
}

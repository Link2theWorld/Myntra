import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/site_address.dart';
import 'package:fl_clash/core/concord/china_geodata.dart';
import 'package:fl_clash/core/concord/outbound_compat.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:fl_clash/core/concord/rule_compat.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';

/// Where a line goes, until each Core has its own names for them. A hidden
/// group goes by its [SiteGroup.id].
abstract final class SiteEnd {
  static const refuse = 'refuse';
  static const home = 'home';

  /// The server on Home that carries UDP.
  static const udp = 'udp';

  /// The server kept for what checks the address.
  static const guard = 'guard';
  static const direct = 'direct';

  /// A plain refusal, for the lines that are filtered as a profile's own are.
  static const reject = 'reject';
}

/// One with [exposedOnly] is for a run that keeps the profile's own rules,
/// where nothing else stops it from leaving directly.
typedef SiteLine = ({String head, String end, String tail, bool exposedOnly});

typedef SiteServer = ({String name, String type, String? server, int? port});

/// Its members come at [runtime], or [excludes] says which to leave out.
typedef SiteServerGroup = ({
  String name,
  String type,
  List<String> members,
  bool runtime,
  bool excludes,
});

Set<String> siteRuleListsOf(Map<String, Object?> config) =>
    switch (config['rule-providers']) {
      final Map<Object?, Object?> lists => {
        for (final name in lists.keys) '$name',
      },
      _ => const {},
    };

/// What a profile offers. [nested] when servers come from subscriptions within
/// it, and [matchTarget] is where its first `MATCH` goes.
class SiteOutbounds {
  final List<SiteServer> servers;
  final List<SiteServerGroup> groups;
  final bool nested;
  final String? matchTarget;

  const SiteOutbounds({
    this.servers = const [],
    this.groups = const [],
    this.nested = false,
    this.matchTarget,
  });

  SiteOutbounds.fromJson(
    Map<String, Object?> json, {
    this.nested = false,
    this.matchTarget,
  }) : servers = [
         for (final server in json['proxies'] as List? ?? const [])
           (
             name: (server as Map)['name'] as String,
             type: server['type'] as String,
             server: server['server'] as String?,
             port: server['port'] as int?,
           ),
       ],
       groups = [
         for (final group in json['proxy-groups'] as List? ?? const [])
           (
             name: (group as Map)['name'] as String,
             type: group['type'] as String,
             members: [
               for (final name in group['members'] as List? ?? const [])
                 name as String,
             ],
             runtime: group['runtime'] == true,
             excludes: group['excludes'] == true,
           ),
       ];
}

enum SiteGroupKind { server, nested, group }

/// A group with a safe name, for a target whose own may hold a comma.
class SiteGroup {
  final String id;
  final SiteGroupKind of;
  final String name;

  const SiteGroup({required this.id, required this.of, required this.name});

  SiteGroup.fromJson(Map<String, Object?> json)
    : id = json['id']! as String,
      of = SiteGroupKind.values.byName(json['of']! as String),
      name = json['name']! as String;

  /// The Cores split a filter at backticks and may trim the names it is for.
  String get filter {
    final text = name.trim();
    final around = text == name ? '' : ' *';
    return '^$around${RegExp.escape(text).replaceAll('`', r'\x60')}$around\$';
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'of': of.name,
    'name': name,
    if (of == SiteGroupKind.nested) 'filter': filter,
  };
}

enum SiteRuleStatus {
  active,
  serverGone,
  followsHome,
  followsDefault,
  onlyDirect,
  needsConfirm,
  elsewhere,
  directRefused,

  /// The Core has no word for what it goes by.
  unsupported,
}

/// [blocked] when the site is held for want of its server, and [waiting] when
/// that one may still show up among nested servers.
typedef SiteRuleState = ({
  SiteRuleStatus status,
  String? server,
  bool blocked,
  bool waiting,
});

class SitePlan {
  final List<SiteLine> site;
  final List<SiteLine> frozen;
  final List<SiteGroup> groups;

  /// As the DNS settings name them: `+.` takes the sites under one along.
  final List<String> directSites;

  /// An older version kept what checks the address on a server beside a rule for
  /// a group that refuses. Such a rule may come to a line that does not.
  final bool keepsChecks;
  final Map<int, SiteRuleState> states;

  final Map<int, SiteTarget> learned;

  const SitePlan({
    this.site = const [],
    this.frozen = const [],
    this.groups = const [],
    this.directSites = const [],
    this.keepsChecks = false,
    this.states = const {},
    this.learned = const {},
  });

  SitePlan.fromJson(Map<String, Object?> json)
    : site = _linesFrom(json['site']),
      frozen = _linesFrom(json['frozen']),
      groups = [
        for (final group in json['groups'] as List? ?? const [])
          SiteGroup.fromJson(Map.from(group as Map)),
      ],
      directSites = [
        for (final site in json['direct'] as List? ?? const []) site as String,
      ],
      keepsChecks = json['checks'] == true,
      states = const {},
      learned = const {};

  bool get isEmpty => length == 0;

  int get length => site.length + frozen.length;

  /// What the Core needs, which the states are no part of.
  Map<String, Object?> toJson() => {
    if (site.isNotEmpty) 'site': site.map(_lineToJson).toList(),
    if (frozen.isNotEmpty) 'frozen': frozen.map(_lineToJson).toList(),
    if (groups.isNotEmpty)
      'groups': [for (final group in groups) group.toJson()],
    if (directSites.isNotEmpty) 'direct': directSites,
    if (keepsChecks) 'checks': true,
  };

  /// Opens the config of a phone, where `core/site_rules.go` looks for it.
  String toComment() => isEmpty
      ? ''
      : '$_planMark${base64Url.encode(utf8.encode(jsonEncode(this)))}\n';
}

const _planMark = '# myntra-sites: v1.';

String withoutSiteComment(String config) => config.startsWith(_planMark)
    ? config.substring(config.indexOf('\n') + 1)
    : config;

Map<String, Object?> _lineToJson(SiteLine line) => {
  'head': line.head,
  'end': line.end,
  if (line.tail.isNotEmpty) 'tail': line.tail,
  if (line.exposedOnly) 'exposed': true,
};

List<SiteLine> _linesFrom(Object? lines) => [
  for (final line in lines as List? ?? const [])
    (
      head: (line as Map)['head'] as String,
      end: line['end'] as String,
      tail: line['tail'] as String? ?? '',
      exposedOnly: line['exposed'] == true,
    ),
];

/// [lines] as the Core reads them. Those [nameOf] has no name for are left out.
List<String> renderSiteLines(
  List<SiteLine> lines, {
  required bool exposed,
  required String? Function(String end) nameOf,
}) => [
  for (final line in lines)
    if (exposed || !line.exposedOnly)
      if (nameOf(line.end) case final name?)
        [line.head, name, if (line.tail.isNotEmpty) line.tail].join(','),
];

String? sitePrintOf(SiteServer server) => switch (server) {
  (:final type, server: final address?, port: final port?, name: _) =>
    '$type|$address|$port'.toLowerCase(),
  _ => null,
};

/// A profile filled in by hand never took the rules of older versions.
bool _counts(SiteRule rule, int profileId, bool isCustom) =>
    rule.scope.holds(profileId) && !(isCustom && rule.from != null);

bool needsSiteOutbounds(
  SiteRules rules,
  int profileId, {
  bool isCustom = false,
}) =>
    rules.rules.any(
      (rule) =>
          rule.target != null &&
          rule.confirmed &&
          _counts(rule, profileId, isCustom),
    ) ||
    !isCustom &&
        rules.frozen.any(
          (rule) => rule.target != null && rule.scope.holds(profileId),
        );

/// Turns [rules] into the lines of one profile. Whatever can't be told or found
/// goes by the server on Home or is refused, never directly. [picks] are what
/// somebody had the groups of the profile go by.
SitePlan planSiteRules(
  SiteRules rules, {
  required int profileId,
  required SiteOutbounds outbounds,
  required bool isMobile,
  bool isCustom = false,
  Set<String> listed = const {},
  Map<String, String> picks = const {},
}) => _Planner(
  profileId: profileId,
  listed: listed,
  outbounds: outbounds,
  picks: picks,
  isMobile: isMobile,
  isCustom: isCustom,
).plan(rules);

enum _Reach { server, reject, direct }

typedef _Found = ({String name, _Reach reach, bool isGroup, SiteServer? only});

typedef _Target = ({SiteGroupKind of, String name});

typedef _Way = ({
  String? end,
  _Target? target,
  SiteRuleState state,
  bool exposedOnly,
});

typedef _Block = ({String site, bool exact, int id, bool isOwn, _Way way});

class _Planner {
  final int profileId;
  final bool isMobile;
  final bool isCustom;
  final Set<String> listed;
  final _Places _places;
  final _groups = <_Target, SiteGroup>{};
  var _keepsChecks = false;

  _Planner({
    required this.profileId,
    required SiteOutbounds outbounds,
    required this.isMobile,
    required this.isCustom,
    required this.listed,
    required Map<String, String> picks,
  }) : _places = _Places(outbounds, picks);

  SitePlan plan(SiteRules rules) {
    final states = <int, SiteRuleState>{};
    final learned = <int, SiteTarget>{};
    final blocks = <_Block>[];
    final byWww = siteRulesByWww([
      for (final rule in rules.rules)
        if (rule.confirmed && _counts(rule, profileId, isCustom)) rule,
    ]);
    for (final rule in rules.rules) {
      if (!rule.confirmed) {
        states[rule.id] = _state(SiteRuleStatus.needsConfirm, rule.target);
        continue;
      }
      if (!_counts(rule, profileId, isCustom)) {
        states[rule.id] = _state(SiteRuleStatus.elsewhere, rule.target);
        continue;
      }
      final way = _wayOf(rule);
      states[rule.id] = way.state;
      if (_learn(rule.target, way) case final target?) {
        learned[rule.id] = target;
      }
      for (final site in [
        rule.site,
        if (byWww.containsKey(rule.www)) rule.www!,
      ]) {
        blocks.add((
          site: site,
          exact: rule.exact && !isSiteAddress(site),
          id: rule.id,
          isOwn: rule.from == null,
          way: way,
        ));
      }
    }
    final kept = _keptOf(blocks, states);
    final ordered = [...kept, ..._guardsOf(kept)]..sort(_compareBlocks);
    final site = <SiteLine>[];
    var hasDirect = false;
    for (final block in ordered) {
      if (isMobile && !hasDirect && block.way.end == SiteEnd.direct) {
        hasDirect = true;
        // Android knows an app by its package.
        for (final app in const ['claude*', 'com.anthropic.*']) {
          site.add(_line('PROCESS-NAME-WILDCARD,$app', SiteEnd.guard));
        }
      }
      site.addAll(_linesOf(block));
    }
    final frozen = <SiteLine>[];
    for (final rule in rules.frozen) {
      if (isCustom || !rule.scope.holds(profileId)) {
        states[rule.id] = _state(SiteRuleStatus.elsewhere, rule.target);
        continue;
      }
      final head = isMobile ? rule.head : concordRuleHead(rule.head);
      if (head == null || !_listsOf(head).every(listed.contains)) {
        states[rule.id] = _state(SiteRuleStatus.unsupported, rule.target);
        continue;
      }
      final way = _wayOfFrozen(rule);
      states[rule.id] = way.state;
      if (_frozenLine(head, rule.tail, way) case final line?) {
        frozen.add(line);
      }
    }
    return SitePlan(
      site: site,
      frozen: frozen,
      groups: _groups.values.toList(),
      directSites: [
        for (final block in ordered)
          if (block.way.end == SiteEnd.direct)
            block.exact ? block.site : '+.${block.site}',
      ],
      keepsChecks: _keepsChecks,
      states: states,
      learned: learned,
    );
  }

  _Way _wayOf(SiteRule rule) => switch (rule.to) {
    SiteRoute.block => _way(SiteEnd.refuse, SiteRuleStatus.active),
    SiteRoute.home => _way(SiteEnd.home, SiteRuleStatus.active),
    SiteRoute.direct => switch (directRefusalOf(rule.site, exact: rule.exact)) {
      null => _way(SiteEnd.direct, SiteRuleStatus.active),
      DirectRefusal.checksAddress => _way(
        SiteEnd.guard,
        SiteRuleStatus.directRefused,
      ),
      _ => _way(SiteEnd.home, SiteRuleStatus.directRefused),
    },
    SiteRoute.server => _wayTo(
      rule.target!,
      isOld: rule.from != null,
      holds: rule.target!.profile == profileId,
    ),
  };

  _Way _wayTo(SiteTarget target, {required bool isOld, required bool holds}) {
    final found = _places.find(target);
    if (found == null) {
      if (_places.nested && holds) {
        return (
          end: null,
          target: (of: SiteGroupKind.nested, name: target.name),
          state: _state(SiteRuleStatus.active, target),
          exposedOnly: false,
        );
      }
      return holds
          ? _way(
              SiteEnd.refuse,
              SiteRuleStatus.serverGone,
              target: target,
              blocked: true,
            )
          : _way(
              SiteEnd.home,
              SiteRuleStatus.followsHome,
              target: target,
              exposedOnly: isOld,
              waiting: _places.nested && target.profile == null,
            );
    }
    final reach = isOld ? _places.defaultReachOf(found.name) : found.reach;
    if (reach == _Reach.direct) {
      // The older version refused what went by a group somebody had refuse.
      final refuses = holds || isOld && _places.picksRefusal(found.name);
      _keepsChecks |= isOld && found.reach == _Reach.reject;
      return _way(
        refuses ? SiteEnd.refuse : SiteEnd.home,
        SiteRuleStatus.onlyDirect,
        target: target,
        exposedOnly: isOld && !holds,
        blocked: holds,
      );
    }
    if (found.reach == _Reach.reject) {
      return _way(SiteEnd.refuse, SiteRuleStatus.active, target: target);
    }
    final isDefault = isOld && _places.isDefault(found.name);
    return (
      end: null,
      target: (
        of: found.isGroup ? SiteGroupKind.group : SiteGroupKind.server,
        name: found.name,
      ),
      state: _state(
        isDefault ? SiteRuleStatus.followsDefault : SiteRuleStatus.active,
        SiteTarget(found.name),
      ),
      exposedOnly: isDefault,
    );
  }

  /// One that follows the default has not been used, so it is not held once
  /// its server leaves.
  SiteTarget? _learn(SiteTarget? target, _Way way) {
    if (target == null ||
        way.target == null ||
        way.exposedOnly ||
        target.profile != null && target.profile != profileId) {
      return null;
    }
    final found = _places.find(target);
    if (found == null) {
      return null;
    }
    final learned = found.name == target.or && found.name != target.name
        ? SiteTarget(
            target.name,
            or: target.or,
            profile: profileId,
            print: target.print,
          )
        : SiteTarget(
            found.name,
            or: target.or,
            profile: profileId,
            print: switch (found.only) {
              final server? => sitePrintOf(server),
              null => null,
            },
          );
    return learned == target ? null : learned;
  }

  /// Leaves one rule for a site where several count, and on a phone only what
  /// it has lines for.
  List<_Block> _keptOf(List<_Block> blocks, Map<int, SiteRuleState> states) {
    final ordered = blocks.sorted(_compareBlocks);
    final settled = <(String, bool)>{};
    final kept = <_Block>[];
    for (final block in ordered) {
      if (settled.contains((block.site, block.exact))) {
        states[block.id] = _state(SiteRuleStatus.elsewhere, null);
        continue;
      }
      final isLeft = block.way.exposedOnly && !_isUnderDirect(block, ordered);
      if (!isLeft) {
        settled.add((block.site, block.exact));
      } else if (isMobile) {
        continue;
      }
      kept.add((
        site: block.site,
        exact: block.exact,
        id: block.id,
        isOwn: block.isOwn,
        way: (
          end: block.way.end,
          target: block.way.target,
          state: block.way.state,
          exposedOnly: isLeft,
        ),
      ));
    }
    return kept;
  }

  /// Left out, such a site would leave with the wider one.
  bool _isUnderDirect(_Block block, List<_Block> ordered) =>
      _closestAbove(block.site, ordered)?.way.end == SiteEnd.direct;

  _Block? _closestAbove(String site, List<_Block> ordered) =>
      ordered.firstWhereOrNull(
        (block) =>
            !block.exact &&
            !block.way.exposedOnly &&
            !isSiteAddress(block.site) &&
            isSiteUnder(site, block.site),
      );

  /// A rule for `cloudflare.com` would take `challenges.cloudflare.com` along,
  /// which has to stay with the rest of what checks the address.
  List<_Block> _guardsOf(List<_Block> ordered) => [
    for (final domain in concordSafeguardedDomains)
      if (_closestAbove(domain, ordered) case final block?
          when block.site != domain &&
              (isMobile || block.way.end == SiteEnd.direct))
        (
          site: domain,
          exact: false,
          id: 0,
          isOwn: true,
          way: _way(SiteEnd.guard, SiteRuleStatus.active),
        ),
  ];

  Iterable<SiteLine> _linesOf(_Block block) {
    final site = block.site;
    final isAddress = isSiteAddress(site);
    final head = switch (block) {
      _ when isAddress => 'IP-CIDR,${site.contains('/') ? site : '$site/32'}',
      (exact: true, site: _, id: _, isOwn: _, way: _) => 'DOMAIN,$site',
      _ => 'DOMAIN-SUFFIX,$site',
    };
    final end = block.way.end;
    if (end == SiteEnd.direct) {
      return _directLines(head);
    }
    return [
      for (final next in [
        end ?? _groupOf(block.way.target!),
        if (end == SiteEnd.home || end == SiteEnd.guard) SiteEnd.udp,
        if (end != SiteEnd.refuse) SiteEnd.refuse,
      ])
        _line(
          head,
          next,
          tail: isAddress ? 'no-resolve' : '',
          exposedOnly: block.way.exposedOnly,
        ),
    ];
  }

  /// Only what a browser loads: a page that asks over UDP would be told the
  /// real address, and so would a remote login on port 443.
  List<SiteLine> _directLines(String head) {
    final browsers = isMobile
        ? null
        : concordProgramsNamed(concordBrowserProcesses);
    return [
      _line(
        _all([
          head,
          'NETWORK,TCP',
          _any(['DST-PORT,80', 'DST-PORT,443']),
          ?browsers,
        ]),
        SiteEnd.direct,
      ),
      _line(
        _all([head, 'NETWORK,UDP', 'DST-PORT,443', ?browsers]),
        SiteEnd.refuse,
      ),
    ];
  }

  List<String> _listsOf(String head) =>
      Rule.parse('$head,${SiteEnd.home}', id: 0).ruleSets;

  _Way _wayOfFrozen(FrozenRule rule) => switch (rule.to) {
    SiteRoute.block => _way(SiteEnd.reject, SiteRuleStatus.active),
    SiteRoute.server => _wayTo(rule.target!, isOld: true, holds: false),
    SiteRoute.home ||
    SiteRoute.direct => _way(SiteEnd.home, SiteRuleStatus.active),
  };

  /// One that follows the default is written all the same, since the filter it
  /// goes through knows the default best.
  SiteLine? _frozenLine(String head, String tail, _Way way) {
    final target = way.target;
    final exposedOnly = target == null && way.exposedOnly;
    if (isMobile && exposedOnly) {
      return null;
    }
    final end = target != null
        ? _groupOf(target)
        : way.end == SiteEnd.refuse
        ? SiteEnd.reject
        : way.end!;
    return _line(head, end, tail: tail, exposedOnly: exposedOnly);
  }

  String _groupOf(_Target target) => _groups
      .putIfAbsent(
        target,
        () => SiteGroup(
          id: 'g${_groups.length + 1}',
          of: target.of,
          name: target.name,
        ),
      )
      .id;
}

SiteRuleState _state(
  SiteRuleStatus status,
  SiteTarget? target, {
  bool blocked = false,
  bool waiting = false,
}) =>
    (status: status, server: target?.name, blocked: blocked, waiting: waiting);

_Way _way(
  String end,
  SiteRuleStatus status, {
  SiteTarget? target,
  bool exposedOnly = false,
  bool blocked = false,
  bool waiting = false,
}) => (
  end: end,
  target: null,
  state: _state(status, target, blocked: blocked, waiting: waiting),
  exposedOnly: exposedOnly,
);

SiteLine _line(
  String head,
  String end, {
  String tail = '',
  bool exposedOnly = false,
}) => (head: head, end: end, tail: tail, exposedOnly: exposedOnly);

String _all(List<String> conditions) => 'AND,(${_bracketed(conditions)})';

String _any(List<String> conditions) => 'OR,(${_bracketed(conditions)})';

String _bracketed(List<String> conditions) =>
    conditions.map((condition) => '($condition)').join(',');

/// The narrower first, so that it is asked before what it is part of.
int _compareBlocks(_Block a, _Block b) {
  int order(bool first, bool second) => (first ? 0 : 1) - (second ? 0 : 1);
  return [
    order(!isSiteAddress(a.site), !isSiteAddress(b.site)),
    _widthOf(b.site) - _widthOf(a.site),
    order(a.exact, b.exact),
    order(a.isOwn, b.isOwn),
    b.id - a.id,
    a.site.compareTo(b.site),
  ].firstWhere((difference) => difference != 0, orElse: () => 0);
}

int _widthOf(String site) => isSiteAddress(site)
    ? int.parse(site.contains('/') ? site.split('/').last : '32')
    : site.split('.').length;

/// Finds a target and tells where it leads, by the rules that the profile's own
/// are kept or dropped by.
class _Places {
  final bool nested;
  final Map<String, String> _picks;
  final Map<String, List<SiteServer>> _byName;
  final Map<String, List<SiteServer>> _byPrint;
  final Map<String, SiteServerGroup> _groups;
  final Map<String, _Reach> _reach;
  late final Set<String> _defaults;

  _Places(SiteOutbounds outbounds, this._picks)
    : nested = outbounds.nested,
      _byName = outbounds.servers.groupListsBy((server) => server.name),
      _byPrint = outbounds.servers
          .where((server) => sitePrintOf(server) != null)
          .groupListsBy((server) => sitePrintOf(server)!),
      _groups = {for (final group in outbounds.groups) group.name: group},
      _reach = {'REJECT': _Reach.reject, 'REJECT-DROP': _Reach.reject} {
    for (final MapEntry(key: name, value: servers) in _byName.entries) {
      _reach[name] = _reachOfServers(servers);
    }
    _reachGroups();
    _defaults = switch (outbounds.matchTarget) {
      final target? => _defaultPath(target),
      null => const {},
    };
  }

  _Found? find(SiteTarget target) {
    if (_byPrint[target.print] case [final server]) {
      final found = _named(server.name);
      if (found?.only == server) {
        return found;
      }
    }
    return _named(target.name) ?? _named(target.or);
  }

  _Found? _named(String? name) {
    if (name == null || concordReservedProxyNames.contains(name)) {
      return null;
    }
    final isGroup = _groups.containsKey(name);
    final servers = _byName[name];
    if (!isGroup && servers == null) {
      return null;
    }
    return (
      name: name,
      reach: _reach[name] ?? _Reach.direct,
      isGroup: isGroup,
      only: isGroup ? null : servers?.singleOrNull,
    );
  }

  bool isDefault(String name) =>
      defaultReachOf(name) == _Reach.server &&
      _defaults.contains(_defaultPath(name).last);

  _Reach defaultReachOf(String name) =>
      _reach[_defaultPath(name).last] ?? _Reach.direct;

  bool picksRefusal(String name) =>
      _reach[_defaultPath(name, _picks).last] == _Reach.reject;

  Set<String> _defaultPath(
    String start, [
    Map<String, String> picks = const {},
  ]) {
    final path = {start};
    while (true) {
      final group = _groups[path.last];
      if (group == null ||
          group.type != 'select' ||
          group.members.isEmpty ||
          group.excludes) {
        return path;
      }
      final pick = picks[group.name];
      if (!path.add(
        group.members.contains(pick) ? pick! : group.members.first,
      )) {
        return path;
      }
    }
  }

  void _reachGroups() {
    final holders = <String, List<String>>{};
    for (final group in _groups.values) {
      _reach.remove(group.name);
      if (group.runtime) {
        _reach[group.name] = _Reach.server;
        continue;
      }
      for (final member in group.members) {
        holders.putIfAbsent(member, () => []).add(group.name);
      }
    }
    for (final best in const [_Reach.server, _Reach.reject]) {
      final reached = [
        for (final MapEntry(:key, :value) in _reach.entries)
          if (value == best) key,
      ];
      while (reached.isNotEmpty) {
        for (final holder
            in holders[reached.removeLast()] ?? const <String>[]) {
          if (!_reach.containsKey(holder)) {
            _reach[holder] = best;
            reached.add(holder);
          }
        }
      }
    }
  }
}

/// Of several by one name the Core may take any, so they are what the worst is.
_Reach _reachOfServers(List<SiteServer> servers) {
  final types = {for (final server in servers) server.type.toLowerCase()};
  if (!types.any(isConcordServerlessType)) {
    return _Reach.server;
  }
  return types.every(const {'reject', 'reject-drop', 'rejectdrop'}.contains)
      ? _Reach.reject
      : _Reach.direct;
}

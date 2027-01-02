import 'dart:convert';
import 'dart:io' show InternetAddress;

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:fl_clash/common/cidr.dart';
import 'package:fl_clash/common/site_rule_plan.dart';

import 'china_geodata.dart';
import 'ech_compat.dart';
import 'inner_groups.dart';
import 'outbound_compat.dart';
import 'udp_pair.dart';

const concordLockdownGroup = 'Myntra';

/// Stands in for a picked server that left, and only refuses.
const concordBlockedGroup = 'Myntra Blocked';

const concordRefusingGroup = <String, dynamic>{
  'name': concordBlockedGroup,
  'type': 'select',
  'hidden': true,
  'proxies': ['REJECT'],
};

/// What a page that checks who a person is runs, and ad lists refuse.
const _identityChecks = ['fpcdn.io', 'fpjs.io', 'fptls.com', 'withpersona.com'];

const concordSafeguardedDomains = <String>[
  'anthropic.com',
  'claude.ai',
  'claude.com',
  'claudeusercontent.com',
  'sentry.io',
  'statsig.com',
  'statsigapi.net',
  'featureassets.org',
  'featuregates.org',
  'prodregistryv2.org',
  'beyondwickedmapping.org',
  'datadoghq.com',
  'datadoghq.eu',
  'browser-intake-datadoghq.com',
  'stripe.com',
  'stripe.network',
  'challenges.cloudflare.com',
  ..._identityChecks,
];

bool isConcordIdentityCheck(String site) =>
    _identityChecks.any((check) => site == check || site.endsWith('.$check'));

const _chinaNameservers = [
  'https://223.5.5.5/dns-query',
  'https://1.12.12.12/dns-query',
];

const _serverlessAdapters = 'Direct|Compatible|Pass|PassRule|Dns|Rematch|Pair';

const _ruleEnds = <String>[
  concordLockdownGroup,
  concordUdpCarrierGroup,
  'REJECT',
];

/// The same whatever rules come and go beside it, so its connections go on.
String concordSiteGroup(SiteGroupKind of, String name) {
  final hash = sha256.convert(utf8.encode('${of.name} $name'));
  return '$concordInnerName ${'$hash'.substring(0, 12)}';
}

String _copyName(String group) => concordSiteGroup(SiteGroupKind.group, group);

const _targetLastTypes = <String>{
  'AND',
  'OR',
  'NOT',
  'DOMAIN-REGEX',
  'PROCESS-NAME-REGEX',
  'PROCESS-PATH-REGEX',
};

final _quotedPayload = RegExp(r'^[^,]*, *"(.*?)" *(?:,(.*))?$', dotAll: true);

const _allMemberKeys = <String>[
  'include-all',
  'include-all-proxies',
  'include-all-providers',
];

const _ipv4LocalPrefixes = <String>[
  '0.0.0.0/8',
  '10.0.0.0/8',
  '127.0.0.0/8',
  '169.254.0.0/16',
  '172.16.0.0/12',
  '192.168.0.0/16',
  '224.0.0.0/4',
  '255.255.255.255/32',
];

const _killswitchLocalPrefixes = <String>{
  '0.0.0.0/8',
  '10.0.0.0/8',
  '169.254.0.0/16',
  '172.16.0.0/12',
  '192.168.0.0/16',
  '224.0.0.0/4',
  '255.255.255.255/32',
};

List<String> buildLockdownLanRules({
  bool lanRejected = true,
  List<String> lanAllowList = const [],
}) {
  return [
    'IP-CIDR6,::/0,REJECT,no-resolve',
    for (final prefix in lanAllowList)
      if (!prefix.contains(':')) 'IP-CIDR,$prefix,DIRECT,no-resolve',
    for (final prefix in _ipv4LocalPrefixes)
      'IP-CIDR,$prefix,${lanRejected && _killswitchLocalPrefixes.contains(prefix) ? 'REJECT' : 'DIRECT'},no-resolve',
  ];
}

/// Routes a merged profile the way the app's mode asks. Global mode, a server
/// list with no rules of its own and a [guarded] run leave through the server
/// picked on Home as the standard edition does, since a guarded run promises
/// that nothing leaves directly; any other profile keeps its rules. [sites]
/// decide ahead of either.
Map<String, dynamic> routeConcordProfile(
  Map<String, dynamic> config, {
  bool guarded = false,
  SitePlan sites = const SitePlan(),
  List<String> lanRules = const [],
  ({String? cnDomainPath, String? cnIpPath}) geodata = (
    cnDomainPath: null,
    cnIpPath: null,
  ),
}) {
  var proxies = [
    for (final proxy in _othersThan(concordUdpCarrierGroup, config['proxies']))
      skipToldName(proxy),
  ];
  var groups = _othersThan(concordUdpCarrierGroup, config['proxy-groups']);
  final rules = _extractStringList(config['rules']);
  var providers = {
    for (final MapEntry(:key, :value) in _extractNamedMap(
      config['proxy-providers'],
    ).entries)
      key: {
        ...value,
        if (value['payload'] case final List<Object?> nodes)
          'payload': [
            for (final node in _extractMapList(nodes)) skipToldName(node),
          ],
      },
  };
  final dns = _askedInSecret(config['dns'], [
    ...proxies,
    for (final list in providers.values) ..._extractMapList(list['payload']),
  ]);
  final global = config['mode'] == 'global';
  final runsOwnRules = !global && !guarded && !_sendsAllToLockdownGroup(rules);
  final listeners = {
    if (config['listeners'] case final List<Object?> doors)
      'listeners': [
        for (final door in _extractMapList(doors))
          {
            ...door,
            // Only the profile's own rules come with its sub-rules.
            if (!runsOwnRules &&
                _isNamed(door['rule']) &&
                !_isNamed(door['proxy']))
              'proxy': concordLockdownGroup,
          },
      ],
  };
  if (runsOwnRules) {
    final offered = _withAppGroups(proxies, groups, providers);
    final site = _SiteRules.beside(
      sites,
      proxies: proxies,
      groups: _groupsByName(offered),
      rules: rules,
    );
    final reach = _reachOf(
      proxies,
      _groupsByName([...offered, ...site.groups]),
    );
    final rest = rules
        .map(_parseRule)
        .where((rule) => rule.type == 'MATCH')
        .firstOrNull
        ?.target;
    final home = reach[rest] == _Reach.server ? rest! : concordLockdownGroup;
    return {
      ...config,
      ...listeners,
      if (dns != null)
        'dns': _askedByRules(
          dns,
          // A name with these in it would read as options, and be passed over.
          home.contains(RegExp('[=&]')) ? concordLockdownGroup : home,
        ),
      if (config.containsKey('proxies')) 'proxies': proxies,
      if (providers.isNotEmpty) 'proxy-providers': providers,
      if (config['rule-providers'] case final Map<Object?, Object?> lists)
        'rule-providers': _downloadUnnamed(_extractNamedMap(lists), home),
      'mode': 'rule',
      'proxy-groups': [
        ...offered,
        for (final group in site.groups) _serverOnlyGroup(group, reach),
      ],
      'rules': [
        ...lanRules,
        ...site.rules,
        ..._identityCheckRules(
          [...site.claude, ...site.frozen, ...rules],
          proxies,
          _groupsByName([...groups, ...site.groups]),
          usual: site.checks,
        ),
        ...site.frozen,
        ...rules,
      ],
    };
  }
  final site = _SiteRules.ahead(sites);
  final groupsByName = _groupsByName([...groups, ...site.groups]);
  final dialers = guarded
      ? _dialersOf({...config}..remove('mesh'), groupsByName)
      : null;
  final downloader = guarded
      ? _downloaderOf(proxies, groupsByName, providers)
      : concordInnerGroup(concordDownloadGroup, const [concordLockdownGroup]);
  final downloaderName = downloader['name'] as String;
  if (proxies.isNotEmpty) {
    providers = _downloadThrough(providers, downloaderName);
  }
  var hosts = const <String, List<String>>{};
  if (dialers != null) {
    if (proxies.isEmpty) {
      // With no server yet, only what the profile names can bring one.
      for (final provider in providers.values) {
        _collectNames('${provider['proxy']}', groupsByName, dialers);
      }
    }
    providers = {
      for (final MapEntry(:key, :value) in providers.entries)
        key: _serversOnly(value),
    };
    final reach = _reachOf(proxies, groupsByName);
    if (!reach.containsKey(concordLockdownGroup)) {
      proxies = _othersThan(concordLockdownGroup, proxies);
      groups = _othersThan(concordLockdownGroup, groups);
    }
    proxies = [
      for (final proxy in proxies)
        if (_isServer(proxy) ||
            proxy['type'] == 'reject' ||
            dialers.contains(proxy['name']))
          proxy,
    ];
    hosts = _serverHosts(config['hosts'], [proxies, ...providers.values]);
  }
  final pins = _pinProfileRules(
    proxies: proxies,
    rawGroups: [...groups, ...site.groups],
    rawRules: [...site.frozen, ...rules],
    siteRules: site.rules,
    ruleProviders: _downloadThrough(
      _extractNamedMap(config['rule-providers']),
      downloaderName,
    ),
    dialers: dialers,
  );
  final china = global
      ? const <String, Map<String, dynamic>>{}
      : buildChinaDirectRuleProviders(
          cnDomainMrsPath: geodata.cnDomainPath,
          cnIpMrsPath: geodata.cnIpPath,
        );
  return {
    for (final MapEntry(:key, :value) in config.entries)
      if (key != 'sub-rules' && (!guarded || key != 'hosts')) key: value,
    ...listeners,
    if (dns != null) 'dns': _askedByRules(dns, concordLockdownGroup),
    'mode': 'rule',
    if (hosts.isNotEmpty) 'hosts': hosts,
    if (config.containsKey('proxies')) 'proxies': proxies,
    if (providers.isNotEmpty) 'proxy-providers': providers,
    'proxy-groups': [
      ..._withAppGroups(proxies, pins.groups, providers),
      if ([
        ...providers.values,
        ...pins.ruleProviders.values,
      ].any((list) => list['proxy'] == downloaderName))
        downloader,
    ],
    'rule-providers': {...pins.ruleProviders, ...china},
    'rules': [
      for (final name in hosts.keys) ...[
        'DOMAIN,$name,$concordLockdownGroup',
        'DOMAIN,$name,REJECT',
      ],
      ...lanRules,
      ...site.rules,
      ..._identityCheckRules(
        [...site.claude, ...pins.pinnedRules],
        proxies,
        groupsByName,
        usual: site.checks,
      ),
      if (china.isNotEmpty)
        ...buildChinaDirectRuleLines(
          hasCnDomain: china.containsKey(concordCnDomainProvider),
          hasCnIp: china.containsKey(concordCnIpProvider),
        ),
      ...pins.pinnedRules,
      'NETWORK,UDP,$concordUdpCarrierGroup',
      'NETWORK,TCP,$concordLockdownGroup',
      'MATCH,REJECT',
    ],
  };
}

String homeGroupOf(
  Map<String, dynamic> config, [
  Map<String, Map<String, dynamic>>? groupsByName,
]) {
  return _homeGroup(
    _extractStringList(config['rules']),
    groupsByName ?? _groupsByName(_extractMapList(config['proxy-groups'])),
  );
}

/// The Core refuses in a group whose pick it does not have, which would undo
/// what [holdMissingPicks] has it go by.
Map<String, String> concordSelectionOf(
  Map<String, dynamic> config,
  Map<String, String> picks,
) {
  final groups = _groupsByName(_extractMapList(config['proxy-groups']));
  bool isGone(Map<String, dynamic> group, String pick) =>
      group['type'] == 'select' &&
      !_extractStringList(group['proxies']).contains(pick) &&
      (!_takesMembersAtRuntime(group) ||
          concordReservedProxyNames.contains(pick));
  return {
    for (final MapEntry(key: name, value: pick) in picks.entries)
      if (groups[name] case final group? when isGone(group, pick))
        ...const {}
      else
        name: pick,
  };
}

/// The Core has a group go by its first member once its pick is gone. What Home
/// goes by refuses instead until the person picks again. Home has no list for
/// the groups beside it, so those follow it unless servers dial through them.
/// The copies that sites go by do the same among themselves.
Map<String, dynamic> holdMissingPicks(
  Map<String, dynamic> config,
  Map<String, String> picks,
) {
  final proxies = _othersThan(concordBlockedGroup, config['proxies']);
  final groups = _othersThan(concordBlockedGroup, config['proxy-groups']);
  final groupsByName = _groupsByName(groups);
  final home = homeGroupOf(config, groupsByName);
  final path = _pickedPath(home, picks, groupsByName);
  final tied = _dialersOf(config, groupsByName);
  _collectNames(home, groupsByName, tied);
  late final siteHome = _siteHome(home, proxies, groupsByName);
  // Nobody can pick again in our own group where it stands in for Home.
  late final sitePath = siteHome == _copyName(home)
      ? _pickedPath(siteHome, picks, groupsByName)
      : const <String>{};
  late final siteTied = _namesBehind(siteHome, groupsByName);
  final servers = _serversOf(proxies);

  final leads = <String, String>{};
  for (final MapEntry(key: name, value: group) in groupsByName.entries) {
    if (group['type'] != 'select' || !_lost(group, picks[name])) {
      continue;
    }
    final isSite = isConcordInnerGroup(name);
    if ((isSite ? sitePath : path).contains(name)) {
      leads[name] = concordBlockedGroup;
    } else if (!(isSite ? siteTied : tied).contains(name)) {
      leads[name] = isSite ? siteHome : home;
    }
  }
  if (servers.isEmpty) {
    // With no server yet, an unguarded group brings one in directly.
    leads.removeWhere((name, _) {
      final group = groupsByName[name]!;
      return _takesMembersAtRuntime(group) &&
          group['empty-fallback'] != 'REJECT';
    });
  }
  if (leads.isEmpty) return config;
  final held = {...path.where(leads.containsKey)};
  final providers = _extractNamedMap(config['proxy-providers']);
  final stuck = {
    if (servers.isNotEmpty)
      for (final MapEntry(:key, :value) in providers.entries)
        if (_downloadsThrough(held, value, groupsByName)) key,
  };
  return {
    ...config,
    if (config.containsKey('proxies')) 'proxies': proxies,
    if (stuck.isNotEmpty)
      'proxy-providers': {
        for (final MapEntry(:key, :value) in providers.entries)
          key: stuck.contains(key)
              ? {...value, 'proxy': concordServersGroup}
              : value,
      },
    'proxy-groups': [
      for (final group in groups)
        if (leads[group['name']] case final lead?)
          {
            ...group,
            'proxies': {lead, ..._extractStringList(group['proxies'])}.toList(),
          }..remove('use-position')
        else
          group,
      if (leads.containsValue(concordBlockedGroup)) concordRefusingGroup,
      if (stuck.isNotEmpty && !groupsByName.containsKey(concordServersGroup))
        concordInnerGroup(concordServersGroup, servers),
    ],
  };
}

/// Where the copies in a routed [config] go whose pick is gone.
String siteHomeOf(Map<String, dynamic> config) {
  final groups = _groupsByName(_extractMapList(config['proxy-groups']));
  return _siteHome(
    homeGroupOf(config, groups),
    _extractMapList(config['proxies']),
    groups,
  );
}

/// One that never leaves directly.
String _siteHome(
  String home,
  List<Map<String, dynamic>> proxies,
  Map<String, Map<String, dynamic>> groups,
) {
  for (final name in [home, concordLockdownGroup]) {
    final copy = _copyName(name);
    if (groups.containsKey(copy)) {
      return copy;
    }
  }
  return _neverLeavesDirectly(home, _reachOf(proxies, groups), groups)
      ? home
      : concordBlockedGroup;
}

bool _neverLeavesDirectly(
  String name,
  Map<String, _Reach> reach,
  Map<String, Map<String, dynamic>> groups,
) => _namesBehind(name, groups).every(
  (name) => switch (groups[name]) {
    final group? =>
      !_takesMembersAtRuntime(group) ||
          group['exclude-type'] == _serverlessAdapters &&
              group['empty-fallback'] == 'REJECT',
    null => reach.containsKey(name),
  },
);

Set<String> _pickedPath(
  String home,
  Map<String, String> picks,
  Map<String, Map<String, dynamic>> groupsByName,
) {
  final path = <String>{};
  String? name = home;
  while (name != null) {
    final group = groupsByName[name];
    if (group?['type'] != 'select' || !path.add(name)) break;
    final pick = picks[name];
    if (_lost(group!, pick)) break;
    final members = _extractStringList(group['proxies']);
    name = members.contains(pick) ? pick : members.firstOrNull;
  }
  return path;
}

String _homeGroup(
  List<String> rules,
  Map<String, Map<String, dynamic>> groupsByName,
) {
  final target = rules
      .map(_parseRule)
      .where((rule) => rule.type == 'MATCH')
      .lastOrNull
      ?.target;
  return groupsByName[target]?['type'] == 'select'
      ? target!
      : concordLockdownGroup;
}

bool _lost(Map<String, dynamic> group, String? pick) =>
    pick != null &&
    pick.isNotEmpty &&
    !concordReservedProxyNames.contains(pick) &&
    !_extractStringList(group['proxies']).contains(pick);

bool _downloadsThrough(
  Set<String> held,
  Map<String, dynamic> provider,
  Map<String, Map<String, dynamic>> groupsByName,
) {
  if (!_isFetched(provider)) return false;
  final proxy = provider['proxy'];
  if (proxy is! String || proxy.isEmpty) return held.isNotEmpty;
  final reached = <String>{};
  _collectNames(proxy, groupsByName, reached);
  return reached.any(held.contains);
}

final class _SiteRules {
  final List<String> rules;

  /// Those of an older version, which go ahead of the profile's own.
  final List<String> frozen;
  final List<Map<String, dynamic>> groups;

  final List<String> claude;

  /// Where [_identityChecks] go beside a blocked site, as beside a list of ads.
  final String? checks;

  const _SiteRules._(
    this.rules,
    this.frozen,
    this.groups,
    this.claude,
    this.checks,
  );

  factory _SiteRules.ahead(SitePlan plan) {
    final groups = {
      for (final group in plan.groups)
        group.id: _siteGroup(group, concordSiteGroup(group.of, group.name)),
    };
    return _SiteRules._render(
      plan,
      exposed: false,
      groupsFor: groups.values.toList,
      nameOf: (end) => switch (end) {
        SiteEnd.home || SiteEnd.guard => concordLockdownGroup,
        SiteEnd.udp => concordUdpCarrierGroup,
        _ => groups[end]?['name'] as String?,
      },
    );
  }

  /// For a run that keeps the profile's own rules, whose [groups] may leave
  /// directly. The sites go by copies that don't.
  factory _SiteRules.beside(
    SitePlan plan, {
    required List<Map<String, dynamic>> proxies,
    required Map<String, Map<String, dynamic>> groups,
    required List<String> rules,
  }) {
    if (plan.isEmpty) {
      return const _SiteRules._([], [], [], [], null);
    }
    final home = _homeGroup(rules, groups);
    final reach = _reachOf(proxies, groups);
    final kept = {
      for (final name in _namesBehind(home, groups))
        if (_neverLeavesDirectly(name, reach, groups)) name,
    };
    final copied = <String>{};
    String copy(String name) {
      if (kept.contains(name)) {
        return name;
      }
      if (!groups.containsKey(name)) {
        return 'REJECT';
      }
      copied.addAll(
        _namesBehind(
          name,
          groups,
        ).where(groups.containsKey).toSet().difference(kept),
      );
      return _copyName(name);
    }

    final follows = copy(
      kept.contains(home) || reach[home] == _Reach.server
          ? home
          : concordLockdownGroup,
    );
    final names = {
      for (final group in plan.groups)
        group.id: group.of == SiteGroupKind.group
            ? copy(group.name)
            : concordSiteGroup(group.of, group.name),
    };
    return _SiteRules._render(
      plan,
      exposed: true,
      groupsFor: () => [
        for (final group in plan.groups)
          if (group.of != SiteGroupKind.group)
            _siteGroup(group, names[group.id]!),
        for (final name in copied) _copyOf(groups[name]!, copied),
      ],
      nameOf: (end) => switch (end) {
        SiteEnd.home || SiteEnd.guard => follows,
        _ => names[end],
      },
    );
  }

  factory _SiteRules._render(
    SitePlan plan, {
    required bool exposed,
    required List<Map<String, dynamic>> Function() groupsFor,
    required String? Function(String end) nameOf,
  }) {
    List<String> render(List<SiteLine> lines) => renderSiteLines(
      lines,
      exposed: exposed,
      nameOf: (end) => switch (end) {
        SiteEnd.refuse || SiteEnd.reject => 'REJECT',
        SiteEnd.direct => 'DIRECT',
        _ => nameOf(end),
      },
    );
    final rules = render(plan.site);
    final frozen = render(plan.frozen);
    return _SiteRules._(
      rules,
      frozen,
      groupsFor(),
      render([
        for (final line in plan.site)
          if (_namesClaude(_parseRule('${line.head},'))) line,
      ]),
      exposed && plan.keepsChecks ||
              _blocks([
                for (final line in plan.site)
                  if (exposed || !line.exposedOnly) line,
              ])
          ? nameOf(SiteEnd.guard)
          : null,
    );
  }

  static bool _blocks(List<SiteLine> lines) => lines.indexed.any(
    (entry) =>
        entry.$2.end == SiteEnd.refuse &&
        !entry.$2.head.startsWith('AND,') &&
        (entry.$1 == 0 || lines[entry.$1 - 1].head != entry.$2.head),
  );

  static Map<String, dynamic> _siteGroup(SiteGroup group, String name) => {
    'name': name,
    'type': 'select',
    'hidden': true,
    if (group.of == SiteGroupKind.nested) ...{
      'include-all-providers': true,
      'filter': group.filter,
    } else
      'proxies': [group.name],
  };

  static Map<String, dynamic> _copyOf(
    Map<String, dynamic> group,
    Set<String> copied,
  ) {
    String nameOf(String name) =>
        copied.contains(name) ? _copyName(name) : name;
    return {
      ...group,
      'name': nameOf('${group['name']}'),
      'hidden': true,
      'proxies': _extractStringList(group['proxies']).map(nameOf).toList(),
      if (group['default-selected'] case final String name)
        'default-selected': nameOf(name),
    };
  }
}

/// Has the copies of groups in a routed [config] follow the [picks] in those
/// they were made of. One that leaves directly has a copy start over.
Map<String, String> siteGroupPicks(
  Map<String, dynamic> config,
  Map<String, String> picks,
) {
  final groups = _groupsByName(_extractMapList(config['proxy-groups']));
  late final serverless = {
    ...concordReservedProxyNames,
    for (final proxy in _extractMapList(config['proxies']))
      if (!_isServer(proxy)) '${proxy['name']}',
  };
  final copied = <String, String>{};
  for (final MapEntry(key: name, value: pick) in picks.entries) {
    final copy = groups[_copyName(name)];
    if (copy == null || copy['type'] != 'select' || pick.isEmpty) {
      continue;
    }
    final members = _extractStringList(copy['proxies']);
    if (members.contains(name)) {
      // A guarded run has it go by the group itself.
      continue;
    }
    final isLeftOut =
        serverless.contains(pick) ||
        _extractStringList(groups[name]?['proxies']).contains(pick);
    final next = [
      _copyName(pick),
      pick,
      if (isLeftOut) ...members.where((name) => name != concordBlockedGroup),
    ].firstWhereOrNull(members.contains);
    if (next != null || !isLeftOut) {
      copied['${copy['name']}'] = next ?? pick;
    }
  }
  return copied;
}

bool _sendsAllToLockdownGroup(List<String> rules) => rules
    .map(_parseRule)
    .any((rule) => rule.type == 'MATCH' && rule.target == concordLockdownGroup);

List<Map<String, dynamic>> _othersThan(String name, Object? items) => [
  for (final item in _extractMapList(items))
    if (item['name'] != name) item,
];

bool _isServer(Map<String, dynamic> proxy) =>
    !isConcordServerlessType('${proxy['type'] ?? ''}');

List<Map<String, dynamic>> _withAppGroups(
  List<Map<String, dynamic>> proxies,
  List<Map<String, dynamic>> groups,
  Map<String, Map<String, dynamic>> providers,
) {
  final servers = proxies.where(_isServer).toList();
  final hasProviders = providers.isNotEmpty;
  return [
    if (![
      ...proxies,
      ...groups,
    ].any((item) => item['name'] == concordLockdownGroup))
      _buildLockdownGroup(
        name: concordLockdownGroup,
        members: [
          for (final proxy in udpCompanionsLast(servers)) '${proxy['name']}',
        ],
        hasProviders: hasProviders,
      ),
    _buildUdpGroup([
      for (final proxy in servers) '${proxy['name']}',
    ], hasProviders: hasProviders),
    ...groups,
  ];
}

/// What servers are dialled through, which may leave directly as a server is
/// dialled anyway.
Set<String> _dialersOf(
  Map<String, dynamic> config,
  Map<String, Map<String, dynamic>> groupsByName,
) {
  final dialers = <String>{};
  for (final key in const ['proxies', 'proxy-providers', 'mesh']) {
    for (final name in _valuesUnder('dialer-proxy', config[key])) {
      _collectNames(name, groupsByName, dialers);
    }
  }
  return dialers;
}

Iterable<String> _valuesUnder(String name, Object? value) sync* {
  if (value is List) {
    yield* value.expand((item) => _valuesUnder(name, item));
  } else if (value is Map) {
    for (final MapEntry(:key, :value) in value.entries) {
      if (_foldKey(key) == name) {
        yield* value is List ? value.map((item) => '$item') : ['$value'];
      }
      yield* _valuesUnder(name, value);
    }
  }
}

/// What lists are downloaded through: the servers where Home's own group waits
/// for one of them.
Map<String, dynamic> _downloaderOf(
  List<Map<String, dynamic>> proxies,
  Map<String, Map<String, dynamic>> groupsByName,
  Map<String, Map<String, dynamic>> providers,
) {
  final servers = _serversOf(proxies);
  final names = <String>{};
  _collectNames(concordLockdownGroup, groupsByName, names);
  final waits =
      providers.isNotEmpty &&
      names.any((name) => _takesMembersAtRuntime(groupsByName[name] ?? {}));
  return waits && servers.isNotEmpty
      ? concordInnerGroup(concordServersGroup, servers)
      : concordInnerGroup(concordDownloadGroup, const [concordLockdownGroup]);
}

List<String> _serversOf(List<Map<String, dynamic>> proxies) => [
  for (final proxy in udpCompanionsLast([...proxies.where(_isServer)]))
    '${proxy['name']}',
];

Map<String, dynamic> _buildUdpGroup(
  List<String> nodes, {
  required bool hasProviders,
}) => {
  'name': concordUdpCarrierGroup,
  'type': 'select',
  'hidden': true,
  'empty-fallback': 'REJECT',
  'proxies': ['REJECT', ...nodes],
  if (hasProviders) ...{
    'include-all-providers': true,
    'exclude-type': _serverlessAdapters,
  },
};

Map<String, dynamic> _buildLockdownGroup({
  required String name,
  required List<String> members,
  required bool hasProviders,
}) {
  final group = <String, dynamic>{
    'name': name,
    'type': 'select',
    'empty-fallback': 'REJECT',
  };
  if (hasProviders) {
    group['include-all-providers'] = true;
    group['exclude-type'] = _serverlessAdapters;
    if (members.isNotEmpty) {
      group['proxies'] = members;
    }
  } else {
    group['proxies'] = members.isNotEmpty ? members : ['REJECT'];
  }
  return group;
}

/// [directSites] are asked through the server all the same, or the resolver
/// near the person would learn what their own address is about to open. One
/// under `.cn` is left to it, which finds the closer copy of the site.
Map<String, dynamic> buildLockdownDns({List<String> directSites = const []}) {
  final askedThrough = directSites.where((site) => !site.endsWith('.cn'));
  const remoteNameservers = [
    'https://1.1.1.1/dns-query',
    'https://8.8.8.8/dns-query',
  ];
  return {
    'enable': true,
    'ipv6': false,
    'enhanced-mode': 'fake-ip',
    'fake-ip-range': fakeIpRange,
    'fake-ip-filter': [
      '+.lan',
      '+.local',
      '+.localdomain',
      '+.home.arpa',
      '+.msftconnecttest.com',
      '+.msftncsi.com',
      '+.ntp.org',
      'time.windows.com',
      'time.apple.com',
      'time.cloudflare.com',
      'time.google.com',
      'time.nist.gov',
    ],
    'respect-rules': true,
    'nameserver': remoteNameservers,
    'default-nameserver': ['223.5.5.5', '119.29.29.29'],
    'proxy-server-nameserver': _chinaNameservers,
    'direct-nameserver': _chinaNameservers,
    if (askedThrough.isNotEmpty) 'direct-nameserver-follow-policy': true,
    'nameserver-policy': {
      for (final domain in concordSafeguardedDomains)
        '+.$domain': remoteNameservers,
      for (final site in askedThrough)
        site: [
          for (final nameserver in remoteNameservers)
            '$nameserver#$concordLockdownGroup',
        ],
    },
  };
}

Map<String, Map<String, dynamic>> _downloadThrough(
  Map<String, Map<String, dynamic>> lists,
  String group,
) => {
  for (final MapEntry(:key, :value) in lists.entries)
    key: _isFetched(value) ? {...value, 'proxy': group} : value,
};

bool _isNamed(Object? name) => name != null && name != '';

/// The Core also takes a list for one to fetch by its `url` alone.
bool _isFetched(Map<String, dynamic> list) =>
    list['type'] == 'http' || list['url'] != null;

/// The rules may send the update of a list that names no proxy directly.
Map<String, Map<String, dynamic>> _downloadUnnamed(
  Map<String, Map<String, dynamic>> lists,
  String group,
) => {
  for (final MapEntry(:key, :value) in lists.entries)
    key: _isFetched(value) && !_isNamed(value['proxy'])
        ? {...value, 'proxy': group}
        : value,
};

final _encryptedNameserver = RegExp(
  r'^(?:https|tls)://[^#]+$',
  caseSensitive: false,
);

/// The Core asks for the key of a node by the name that node hides, which the
/// network can read on its way to a plain nameserver.
Object? _askedInSecret(Object? dns, List<Map<String, dynamic>> nodes) {
  final names = nodes.where(asksToHideName).expand(_sitesBehind).toSet();
  if (dns is! Map<Object?, Object?> || names.isEmpty) return dns;
  final servers = [
    ..._extractStringList(
      dns['proxy-server-nameserver'] ?? dns['nameserver'],
    ).where(_encryptedNameserver.hasMatch),
  ];
  final policy = {
    for (final name in names)
      name: [
        for (final server in servers.isEmpty ? _chinaNameservers : servers)
          '$server#DIRECT',
      ],
  };
  return {
    ...dns,
    // The Core goes by the first that fits a name.
    'nameserver-policy': {
      ...policy,
      if (dns['nameserver-policy'] case final Map<Object?, Object?> own) ...own,
      ...policy,
    },
  };
}

Iterable<String> _sitesBehind(Map<String, dynamic> node) {
  final told = [
    for (final key in const ['servername', 'sni'])
      if (node[key] case final String name when name.trim().isNotEmpty)
        name.trim(),
  ];
  return told.isNotEmpty && node['type'] != 'ss'
      ? told
      : const ['host', 'server'].expand((key) => _valuesUnder(key, node));
}

/// The Core has no `RULES` for a nameserver to go by, and would refuse it.
Object? _askedByRules(Object? dns, String group) => switch (dns) {
  final List<Object?> items => [
    for (final item in items) _askedByRules(item, group),
  ],
  final Map<Object?, Object?> map => {
    for (final MapEntry(:key, :value) in map.entries)
      '$key': _askedByRules(value, group),
  },
  final String server => server.replaceFirstMapped(
    RegExp(r'([#&])RULES(?=&|$)'),
    (match) => '${match[1]}$group',
  ),
  _ => dns,
};

/// Leaves nested subscriptions only servers, since the Core looks a name up
/// among theirs before any other.
Map<String, dynamic> _serversOnly(Map<String, dynamic> provider) {
  final excluded = _excludingServerless(provider);
  final types = excluded.toLowerCase().split('|');
  return {
    ...provider,
    'exclude-type': excluded,
    'override': _renamingRuleEnds(provider['override']),
    // The Core takes an empty payload, but refuses one it leaves nothing of.
    if (provider['payload'] is List)
      'payload': [
        for (final node in _extractMapList(provider['payload']))
          if (!types.contains('${node['type']}'.toLowerCase())) node,
      ],
  };
}

Map<String, dynamic> _renamingRuleEnds(Object? value) {
  final own = value is Map ? _foldKeys(value) : const <String, dynamic>{};
  final prefix = RegExp.escape('${own['additional-prefix'] ?? ''}');
  final suffix = RegExp.escape('${own['additional-suffix'] ?? ''}');
  final affixed = RegExp('^$prefix(.*)$suffix\$');
  return {
    ...own,
    'proxy-name': [
      if (own['proxy-name'] case final List<dynamic> renames) ...renames,
      for (final end in _ruleEnds)
        if (affixed.firstMatch(end)?[1] case final name?)
          {'pattern': '^$name\$', 'target': '$name [node]'},
    ],
  };
}

String _excludingServerless(Map<String, dynamic> map) =>
    switch (map['exclude-type']) {
      final String types when types.isNotEmpty => '$types|$_serverlessAdapters',
      _ => _serverlessAdapters,
    };

/// The Core draws one address of a name for the rules and another to dial, so
/// of [hosts] only what the servers in [outbounds] are dialled at stays.
Map<String, List<String>> _serverHosts(Object? hosts, Object? outbounds) {
  if (hosts is! Map || hosts.isEmpty) return const {};
  final table = _HostTable();
  hosts.forEach((name, value) => table.add('$name', value));
  final plainName = RegExp(r'^[a-z0-9_-]+(\.[a-z0-9_-]+)+$');
  return {
    for (final server in _valuesUnder('server', outbounds))
      if (normalizeServerHost(server) case final name
          when plainName.hasMatch(name))
        if (table.addressesOf(name) case final addresses
            when addresses.isNotEmpty)
          name: addresses,
  };
}

/// `hosts` as the Core searches it: a label written out, then `*`, then `+`.
final class _HostTable {
  final _labels = <String, _HostTable>{};
  Object? _value;

  void add(String name, Object? value) {
    var at = this;
    for (final label in name.toLowerCase().split('.').reversed) {
      if (label == '+') at._value = value;
      at = at._labels.putIfAbsent(label, _HostTable.new);
    }
    at._value = value;
  }

  Object? _find(List<String> labels) {
    if (labels.isEmpty) return _value;
    final rest = labels.sublist(1);
    return _labels[labels.first]?._find(rest) ??
        _labels['*']?._find(rest) ??
        _labels['+']?._value;
  }

  List<String> addressesOf(String name) {
    final followed = <String>{};
    var next = name;
    while (followed.add(next)) {
      final values = _extractStringList(
        _find(next.split('.').reversed.toList()),
      );
      final addresses = [
        for (final value in values)
          if (InternetAddress.tryParse(value) case final ip?
              when !value.contains('%'))
            ip.address,
      ];
      if (addresses.length == values.length) return addresses;
      if (values.length > 1) break;
      next = values.single.toLowerCase();
    }
    return const [];
  }
}

enum _Reach { reject, server }

final class _PinResult {
  final List<String> pinnedRules;
  final List<Map<String, dynamic>> groups;
  final Map<String, Map<String, dynamic>> ruleProviders;

  const _PinResult({
    required this.pinnedRules,
    required this.groups,
    required this.ruleProviders,
  });
}

Map<String, _Reach> _reachOfNodes(List<Map<String, dynamic>> proxies) {
  final nodes = <String, _Reach>{
    'REJECT': _Reach.reject,
    'REJECT-DROP': _Reach.reject,
  };
  for (final proxy in proxies) {
    final name = (proxy['name'] as String?) ?? '';
    final type = ((proxy['type'] as String?) ?? '').toLowerCase();
    if (type == 'reject') {
      nodes[name] = _Reach.reject;
    } else if (!isConcordServerlessType(type)) {
      nodes[name] = _Reach.server;
    }
  }
  return nodes;
}

Map<String, Map<String, dynamic>> _groupsByName(
  List<Map<String, dynamic>> groups,
) => {
  for (final group in groups)
    if (group['name'] case final String name when name.isNotEmpty) name: group,
};

/// Has [_identityChecks] leave where [rules] name for claude.ai, or else by the
/// server in use, ahead of any rule there that refuses.
List<String> _identityCheckRules(
  List<String> rules,
  List<Map<String, dynamic>> proxies,
  Map<String, Map<String, dynamic>> groupsByName, {
  String? usual,
}) {
  final reach = _reachOf(proxies, groupsByName);
  final ends = <String, String>{};
  _Reach? endOf(String name) {
    final path = _defaultPath(name, groupsByName, ends);
    final end = ends[path.last] ?? path.last;
    for (final step in path) {
      ends[step] = end;
    }
    return reach[end];
  }

  bool refuses(String name) =>
      reach[name] == _Reach.reject || endOf(name) == _Reach.reject;

  final parsed = rules.map(_parseRule).toList();
  final isRefusing = parsed.any(
    (rule) => rule.type != 'MATCH' && refuses(rule.target),
  );
  if (!isRefusing && usual == null) {
    return const [];
  }
  final claude = parsed.where(_namesClaude).firstOrNull?.target;
  final rest = parsed.where((rule) => rule.type == 'MATCH').firstOrNull?.target;
  final target =
      claude != null &&
          (isRefusing ? !refuses(claude) : endOf(claude) == _Reach.server)
      ? claude
      : !isRefusing
      ? usual!
      : rest != null && endOf(rest) == _Reach.server
      ? rest
      : concordLockdownGroup;
  return [
    for (final domain in _identityChecks) 'DOMAIN-SUFFIX,$domain,$target',
  ];
}

bool _namesClaude(({String type, String payload, String target}) rule) {
  const claude = 'claude.ai';
  final payload = rule.payload.toLowerCase();
  return switch (rule.type) {
    'DOMAIN' => payload == claude,
    'DOMAIN-SUFFIX' => '.$claude'.endsWith('.$payload'),
    'DOMAIN-KEYWORD' => claude.contains(payload),
    _ => false,
  };
}

/// Pins the rules that end at a server or refuse. With [dialers], groups no
/// rule reaches keep only servers too, since the Core tests what is in them.
_PinResult _pinProfileRules({
  required List<Map<String, dynamic>> proxies,
  required List<Map<String, dynamic>> rawGroups,
  required List<String> rawRules,
  required Map<String, Map<String, dynamic>> ruleProviders,
  List<String> siteRules = const [],
  Set<String>? dialers,
}) {
  final groupsByName = _groupsByName(rawGroups);
  final reach = _reachOf(proxies, groupsByName);

  var rules = rawRules;
  var catchAll = <String>{};
  final matchIndex = rules.indexWhere(
    (line) => _parseRule(line).type == 'MATCH',
  );
  if (matchIndex >= 0) {
    final parsed = _parseRule(rules[matchIndex]);
    catchAll = _defaultPath(parsed.target, groupsByName);
    rules = rules.sublist(0, matchIndex);
  }

  final pinned = <String>[];
  final keeps = <String, bool>{};
  final usedProviders = <String>{};
  final reached = <String>{};
  if (dialers != null) {
    _collectNames(concordLockdownGroup, groupsByName, reached);
  }
  for (final line in siteRules) {
    _collectNames(_parseRule(line).target, groupsByName, reached);
  }

  for (final line in rules) {
    final parsed = _parseRule(line);
    if (parsed.type.isEmpty ||
        parsed.type == 'SUB-RULE' ||
        _usesExternalGeoRule(parsed.type, parsed.payload) ||
        dialers != null && _asksScript(parsed.type, parsed.payload) ||
        !_keepsTarget(parsed.target, catchAll, reach, groupsByName, keeps)) {
      continue;
    }
    final referencedSets = _extractRuleSetRefs(parsed.type, parsed.payload);
    if (referencedSets.any((name) => !ruleProviders.containsKey(name))) {
      continue;
    }
    usedProviders.addAll(referencedSets);
    _collectNames(parsed.target, groupsByName, reached);
    pinned.add(line);
  }

  final filteredRuleProviders = <String, Map<String, dynamic>>{
    for (final entry in ruleProviders.entries)
      if (usedProviders.contains(entry.key)) entry.key: entry.value,
  };

  final updatedGroups = [
    for (final group in rawGroups)
      if (isConcordInnerGroup(group['name']) &&
          !reached.contains(group['name']))
        ...const <Map<String, dynamic>>[]
      else if (reached.contains(group['name']) ||
          !(dialers?.contains(group['name']) ?? true))
        _serverOnlyGroup(group, reach)
      else
        group,
  ];

  return _PinResult(
    pinnedRules: pinned,
    groups: updatedGroups,
    ruleProviders: filteredRuleProviders,
  );
}

bool _takesMembersAtRuntime(Map<String, dynamic> group) {
  if (_extractStringList(group['use']).isNotEmpty) {
    return true;
  }
  for (final key in _allMemberKeys) {
    if (group[key] == true || '${group[key]}' == 'true') {
      return true;
    }
  }
  return false;
}

bool _excludesMembers(Map<String, dynamic> group) {
  final filter = group['exclude-filter'];
  final types = group['exclude-type'];
  return (filter is String && filter.isNotEmpty) ||
      (types is String && types.isNotEmpty);
}

/// Must list what `outboundsOf` in `core/profile_base.go` does.
Map<String, dynamic> profileOutboundsOf(Map<String, dynamic> config) => {
  for (final key in const ['proxies', 'proxy-groups'])
    key: [
      for (final item in _extractMapList(_foldKeys(config)[key]))
        {
          'name': '${item['name'] ?? ''}',
          'type': '${item['type'] ?? ''}',
          'server': ?item['server']?.toString(),
          'port': ?int.tryParse('${item['port']}'),
          if (item['proxies'] != null)
            'members': _extractStringList(item['proxies']),
          if (_takesMembersAtRuntime(item)) 'runtime': true,
          if (_excludesMembers(item)) 'excludes': true,
        },
    ],
};

/// The best each name comes to; one that only leaves directly is not in it.
Map<String, _Reach> _reachOf(
  List<Map<String, dynamic>> proxies,
  Map<String, Map<String, dynamic>> groups,
) {
  final reach = _reachOfNodes(proxies);
  final holders = <String, List<String>>{};
  for (final MapEntry(key: name, value: group) in groups.entries) {
    reach.remove(name);
    if (_takesMembersAtRuntime(group)) {
      reach[name] = _Reach.server;
      continue;
    }
    for (final member in _extractStringList(group['proxies'])) {
      holders.putIfAbsent(member, () => []).add(name);
    }
  }
  for (final best in const [_Reach.server, _Reach.reject]) {
    final found = [
      for (final MapEntry(:key, :value) in reach.entries)
        if (value == best) key,
    ];
    while (found.isNotEmpty) {
      for (final holder in holders[found.removeLast()] ?? const <String>[]) {
        if (reach.containsKey(holder)) continue;
        reach[holder] = best;
        found.add(holder);
      }
    }
  }
  return reach;
}

Set<String> _defaultPath(
  String start,
  Map<String, Map<String, dynamic>> groups, [
  Map<String, Object?> until = const {},
]) {
  final path = <String>{start};
  var current = start;
  while (!until.containsKey(current)) {
    final group = groups[current];
    if (group == null) return path;
    final members = _extractStringList(group['proxies']);
    if (group['type'] != 'select' ||
        members.isEmpty ||
        _excludesMembers(group)) {
      return path;
    }
    current = members.first;
    if (!path.add(current)) {
      return path;
    }
  }
  return path;
}

/// The names on a default path all fare as its end does, [catchAll] being one
/// too, so [known] takes the answer for each.
bool _keepsTarget(
  String target,
  Set<String> catchAll,
  Map<String, _Reach> reach,
  Map<String, Map<String, dynamic>> groups,
  Map<String, bool> known,
) {
  final path = _defaultPath(target, groups, known);
  final keeps =
      known[path.last] ??
      switch (reach[path.last]) {
        _Reach.reject => true,
        _Reach.server => !catchAll.contains(path.last),
        null => false,
      };
  for (final name in path) {
    known[name] = keeps;
  }
  return keeps;
}

Map<String, dynamic> _serverOnlyGroup(
  Map<String, dynamic> group,
  Map<String, _Reach> reach,
) {
  final members = [
    for (final name in _extractStringList(group['proxies']))
      if (reach.containsKey(name)) name,
  ];
  return {
    ...group,
    'proxies': members.isEmpty && !_takesMembersAtRuntime(group)
        ? const ['REJECT']
        : members,
    'exclude-type': _excludingServerless(group),
    'empty-fallback': 'REJECT',
  };
}

Set<String> _namesBehind(
  String name,
  Map<String, Map<String, dynamic>> groups,
) {
  final names = <String>{};
  _collectNames(name, groups, names);
  return names;
}

void _collectNames(
  String name,
  Map<String, Map<String, dynamic>> groups,
  Set<String> into,
) {
  final pending = [name];
  while (pending.isNotEmpty) {
    final next = pending.removeLast();
    if (into.add(next)) {
      pending.addAll(_extractStringList(groups[next]?['proxies']));
    }
  }
}

/// The Core refuses a profile over a rule whose script it does not have.
bool _asksScript(String type, String payload) =>
    type == 'SCRIPT' ||
    const {'AND', 'OR', 'NOT'}.contains(type) &&
        payload.toUpperCase().contains(RegExp(r'\(\s*SCRIPT\s*,'));

bool _usesExternalGeoRule(String type, String payload) {
  switch (type) {
    case 'GEOSITE':
    case 'IP-ASN':
    case 'SRC-IP-ASN':
      return true;
    case 'GEOIP':
    case 'SRC-GEOIP':
      return payload.trim().toLowerCase() != 'lan';
    case 'AND':
    case 'OR':
    case 'NOT':
      final upper = payload.toUpperCase();
      if (upper.contains('GEOSITE,') ||
          upper.contains('IP-ASN,') ||
          upper.contains('SRC-IP-ASN,')) {
        return true;
      }
      final geoMatches = RegExp(
        r'(?:^|[(,])\s*(?:SRC-)?GEOIP\s*,\s*([^,)]+)',
      ).allMatches(upper);
      for (final match in geoMatches) {
        final code = (match.group(1) ?? '').trim();
        if (code.isNotEmpty && code != 'LAN') {
          return true;
        }
      }
      return false;
    default:
      return false;
  }
}

List<String> _extractRuleSetRefs(String type, String payload) {
  if (type == 'RULE-SET') {
    final name = payload.trim();
    return name.isEmpty ? const [] : [name];
  }
  if (type != 'AND' && type != 'OR' && type != 'NOT') {
    return const [];
  }
  final matches = RegExp(
    r'\(\s*RULE-SET\s*,\s*([^,)]+)',
    caseSensitive: false,
  ).allMatches(payload);
  return [
    for (final match in matches)
      if ((match.group(1) ?? '').trim().isNotEmpty) match.group(1)!.trim(),
  ];
}

List<String> _fieldsOf(String text) => [
  for (final field in text.split(','))
    field.startsWith(' ') || field.endsWith(' ')
        ? field.replaceAll(RegExp(r'^ +| +$'), '')
        : field,
];

/// Splits a rule as the Core does, so that both take the same target from it.
({String type, String payload, String target}) _parseRule(String line) {
  final [head, ...rest] = _fieldsOf(line);
  final type = head.toUpperCase().replaceAll('ß', 'SS');
  if (type == 'URL-REGEX' || type == 'USER-AGENT') {
    if (_quotedPayload.firstMatch(line) case final quoted?) {
      return (
        type: type,
        payload: quoted[1]!,
        target: _fieldsOf(quoted[2] ?? '').first,
      );
    }
  }
  if (type == 'MATCH') {
    return (type: type, payload: '', target: rest.firstOrNull ?? '');
  }
  if (_targetLastTypes.contains(type) && rest.length > 1) {
    final payload = rest.sublist(0, rest.length - 1).join(',');
    return (type: type, payload: payload, target: rest.last);
  }
  return (
    type: type,
    payload: rest.firstOrNull ?? '',
    target: rest.elementAtOrNull(1) ?? '',
  );
}

List<Map<String, dynamic>> _extractMapList(Object? value) {
  if (value is! List) return const [];
  return [
    for (final item in value)
      if (item is Map) _foldKeys(item),
  ];
}

/// The Core passes over any other key without a word, be it an `ECH-Opts`.
String _foldKey(Object? key) =>
    switch ('$key'.toLowerCase().replaceAll('_', '-')) {
      'alterid' => 'alterId',
      final name => name,
    };

Map<String, dynamic> _foldKeys(Map<dynamic, dynamic> map) {
  final folded = <String, dynamic>{};
  map.forEach((key, value) {
    final name = _foldKey(key);
    if (key == name || !folded.containsKey(name)) {
      folded[name] =
          const {'ech-opts', 'plugin-opts'}.contains(name) && value is Map
          ? _foldKeys(value)
          : value;
    }
  });
  return folded;
}

Map<String, Map<String, dynamic>> _extractNamedMap(Object? value) {
  if (value is! Map) return const {};
  final result = <String, Map<String, dynamic>>{};
  for (final entry in value.entries) {
    if (entry.key is String && entry.value is Map) {
      result[entry.key as String] = _foldKeys(entry.value as Map);
    }
  }
  return result;
}

List<String> _extractStringList(Object? value) => switch (value) {
  null => const [],
  final List<dynamic> items => [for (final item in items) '$item'],
  _ => ['$value'],
};

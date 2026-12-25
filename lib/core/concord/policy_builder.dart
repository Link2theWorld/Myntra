import 'dart:convert';

import 'package:fl_clash/common/yaml.dart';
import 'package:yaml/yaml.dart' show YamlException;

import 'china_geodata.dart';
import 'outbound_compat.dart';
import 'udp_pair.dart';

const concordLockdownGroup = 'Myntra';
const concordSafeguardGroup = 'Safeguard';

/// Stands in for a picked server that left, and only refuses.
const concordBlockedGroup = 'Myntra Blocked';

const concordRefusingGroup = <String, dynamic>{
  'name': concordBlockedGroup,
  'type': 'select',
  'hidden': true,
  'proxies': ['REJECT'],
};

const concordSafeguardedDomains = <String>[
  'anthropic.com',
  'claude.ai',
  'claude.com',
  'claudeusercontent.com',
  'fpcdn.io',
  'fpjs.io',
  'fptls.com',
  'sentry.io',
  'withpersona.com',
];

const concordSafeguardedProcesses = <String>['claude*'];

const _serverlessAdapters = 'Direct|Compatible|Pass|PassRule|Dns|Rematch|Pair';

const _ruleEnds = <String>[
  concordLockdownGroup,
  concordUdpCarrierGroup,
  'REJECT',
];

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

enum ConcordRoutingMode { global, chinaDirect }

final class ConcordPolicyOptions {
  final int mixedPort;
  final ConcordRoutingMode routingMode;
  final bool includeLanRules;
  final bool lanRejected;
  final List<String> lanAllowList;
  final String? cnDomainMrsPath;
  final String? cnIpMrsPath;
  final Map<String, String> selectedGroups;
  final bool enableDns;

  const ConcordPolicyOptions({
    required this.mixedPort,
    this.routingMode = ConcordRoutingMode.global,
    this.includeLanRules = true,
    this.lanRejected = true,
    this.lanAllowList = const [],
    this.cnDomainMrsPath,
    this.cnIpMrsPath,
    this.selectedGroups = const {},
    this.enableDns = false,
  });
}

final class ConcordBuiltPolicy {
  final String content;
  final Map<String, dynamic> config;
  final List<String> selectableNodes;
  final List<String> allNodes;
  final Map<String, String> initialSelection;
  final String? initialUdpCarrier;
  final List<String> pinnedRules;
  final List<ConcordCompatibilityWarning> warnings;

  const ConcordBuiltPolicy({
    required this.content,
    required this.config,
    required this.selectableNodes,
    required this.allNodes,
    required this.initialSelection,
    required this.initialUdpCarrier,
    required this.pinnedRules,
    required this.warnings,
  });
}

List<String> buildSafeguardRuleLines() {
  return [
    for (final domain in concordSafeguardedDomains)
      'DOMAIN-SUFFIX,$domain,$concordSafeguardGroup',
    for (final pattern in concordSafeguardedProcesses)
      'PROCESS-NAME-WILDCARD,$pattern,$concordSafeguardGroup',
  ];
}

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

ConcordBuiltPolicy buildConcordPolicy(
  String source,
  ConcordPolicyOptions options,
) {
  final Object? document;
  try {
    document = loadPlainYaml(source);
  } on YamlException {
    throw const FormatException('Invalid YAML');
  }
  if (document is! Map) {
    throw const FormatException('Profile must be a YAML mapping');
  }

  final rawProxies = _extractMapList(document['proxies']);
  final rawGroups = _extractMapList(document['proxy-groups']);
  final rawProxyProviders = _extractNamedMap(document['proxy-providers']);
  final rawRuleProviders = _extractNamedMap(document['rule-providers']);
  final rawRules = _extractStringList(document['rules']);

  if (rawProxies.isEmpty && rawProxyProviders.isEmpty) {
    throw const FormatException('No inline proxies or proxy providers');
  }

  final validProxies = <Map<String, dynamic>>[];
  final proxyNames = <String>{};
  for (final node in rawProxies) {
    final type = node['type'];
    final server = node['server'];
    final name = node['name'];
    if (type is! String ||
        type.trim().isEmpty ||
        server is! String ||
        server.trim().isEmpty ||
        isConcordServerlessType(type)) {
      throw const FormatException('Invalid proxy');
    }
    if (name is! String ||
        name.trim().isEmpty ||
        !proxyNames.add(name) ||
        concordReservedProxyNames.contains(name)) {
      throw const FormatException('Invalid proxy name');
    }
    validProxies.add(Map<String, dynamic>.from(node));
  }

  final warnings = analyzeOutboundCompatibility(validProxies);

  final proxyProviders = validProxies.isNotEmpty
      ? _downloadThroughServer(rawProxyProviders)
      : {
          for (final entry in rawProxyProviders.entries)
            entry.key: Map<String, dynamic>.from(entry.value),
        };
  final ruleProviders = _downloadThroughServer(rawRuleProviders);

  final pinResult = _pinProfileRules(
    proxies: validProxies,
    rawGroups: rawGroups,
    rawRules: rawRules,
    ruleProviders: ruleProviders,
  );

  final selectableNodes = [
    for (final proxy in udpCompanionsLast(validProxies))
      proxy['name'] as String,
  ];
  final allNodes = <String>[];
  final candidates = <ConcordOutboundCandidate>[];
  for (final proxy in validProxies) {
    final name = proxy['name'] as String;
    final type = (proxy['type'] as String).toLowerCase();
    final server = proxy['server'] as String;
    allNodes.add(name);
    candidates.add(
      ConcordOutboundCandidate(
        name: name,
        type: type,
        server: server,
        supportUdp: proxySupportsUdpByConfig(proxy),
      ),
    );
  }

  final myntraGroup = _buildLockdownGroup(
    name: concordLockdownGroup,
    members: selectableNodes,
    hasProviders: proxyProviders.isNotEmpty,
  );
  final safeguardGroup = _buildLockdownGroup(
    name: concordSafeguardGroup,
    members: [concordLockdownGroup, ...selectableNodes],
    hasProviders: proxyProviders.isNotEmpty,
  );
  final udpGroup = _buildUdpGroup(
    allNodes,
    hasProviders: proxyProviders.isNotEmpty,
  );

  final profileGroups = <Map<String, dynamic>>[
    for (final group in pinResult.groups)
      if (!const {
        concordLockdownGroup,
        concordSafeguardGroup,
        concordUdpCarrierGroup,
      }.contains(group['name']))
        group,
  ];

  final mergedRuleProviders = <String, Map<String, dynamic>>{
    ...pinResult.ruleProviders,
  };
  final chinaDirectRules = <String>[];
  if (options.routingMode == ConcordRoutingMode.chinaDirect) {
    final chinaProviders = buildChinaDirectRuleProviders(
      cnDomainMrsPath: options.cnDomainMrsPath,
      cnIpMrsPath: options.cnIpMrsPath,
    );
    mergedRuleProviders.addAll(chinaProviders);
    chinaDirectRules.addAll(
      buildChinaDirectRuleLines(
        hasCnDomain: chinaProviders.containsKey(concordCnDomainProvider),
        hasCnIp: chinaProviders.containsKey(concordCnIpProvider),
      ),
    );
  }

  final rules = <String>[
    if (options.includeLanRules)
      ...buildLockdownLanRules(
        lanRejected: options.lanRejected,
        lanAllowList: options.lanAllowList,
      )
    else
      'IP-CIDR6,::/0,REJECT,no-resolve',
    ...buildSafeguardRuleLines(),
    ...chinaDirectRules,
    ...pinResult.pinnedRules,
    'NETWORK,UDP,$concordUdpCarrierGroup',
    'NETWORK,TCP,$concordLockdownGroup',
    'MATCH,REJECT',
  ];

  final requestedMain = options.selectedGroups[concordLockdownGroup] ?? '';
  final initialMain =
      requestedMain.isEmpty || concordReservedProxyNames.contains(requestedMain)
      ? selectableNodes.firstOrNull
      : requestedMain;
  final selectedCandidate = initialMain == null
      ? null
      : candidates.cast<ConcordOutboundCandidate?>().firstWhere(
          (item) => item?.name == initialMain,
          orElse: () => null,
        );
  final initialUdpCarrier = pairUdpCarrier(selectedCandidate, candidates);

  final initialSelection = <String, String>{
    for (final entry in options.selectedGroups.entries)
      if (entry.key != concordUdpCarrierGroup) entry.key: entry.value,
    concordLockdownGroup: ?initialMain,
    concordUdpCarrierGroup: initialUdpCarrier ?? 'REJECT',
  };

  final config = holdMissingPicks({
    'mode': 'rule',
    'ipv6': false,
    'mixed-port': options.mixedPort,
    'bind-address': '127.0.0.1',
    'allow-lan': false,
    if (validProxies.isNotEmpty) 'proxies': validProxies,
    if (proxyProviders.isNotEmpty) 'proxy-providers': proxyProviders,
    'proxy-groups': [myntraGroup, safeguardGroup, udpGroup, ...profileGroups],
    if (mergedRuleProviders.isNotEmpty) 'rule-providers': mergedRuleProviders,
    'rules': rules,
    if (options.enableDns) 'dns': buildLockdownDns(),
  }, initialSelection);

  return ConcordBuiltPolicy(
    content: jsonEncode(config),
    config: config,
    selectableNodes: List<String>.unmodifiable(selectableNodes),
    allNodes: List<String>.unmodifiable(allNodes),
    initialSelection: Map<String, String>.unmodifiable(initialSelection),
    initialUdpCarrier: initialUdpCarrier,
    pinnedRules: List<String>.unmodifiable(pinResult.pinnedRules),
    warnings: List<ConcordCompatibilityWarning>.unmodifiable(warnings),
  );
}

/// Routes a merged profile the way the app's mode asks. Global mode, a server
/// list with no rules of its own and a [guarded] run leave through the server
/// picked on Home as the standard edition does, since a guarded run promises
/// that nothing leaves directly; any other profile keeps its rules.
Map<String, dynamic> routeConcordProfile(
  Map<String, dynamic> config, {
  bool guarded = false,
  List<String> lanRules = const [],
  ({String? cnDomainPath, String? cnIpPath}) geodata = (
    cnDomainPath: null,
    cnIpPath: null,
  ),
}) {
  var proxies = _othersThan(concordUdpCarrierGroup, config['proxies']);
  var groups = _othersThan(concordUdpCarrierGroup, config['proxy-groups']);
  final rules = _extractStringList(config['rules']);
  var providers = _extractNamedMap(config['proxy-providers']);
  final global = config['mode'] == 'global';
  if (!global && !guarded && !_sendsAllToLockdownGroup(rules)) {
    return {
      ...config,
      'mode': 'rule',
      'proxy-groups': _withAppGroups(proxies, groups, providers),
      'rules': [...lanRules, ...rules],
    };
  }
  final groupsByName = _groupsByName(groups);
  final dialers = guarded ? _dialersOf(config, groupsByName) : null;
  final downloader = guarded
      ? _downloaderOf(proxies, groupsByName, providers)
      : concordLockdownGroup;
  if (proxies.isNotEmpty) {
    providers = _downloadThroughServer(providers, downloader);
  }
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
    final nodes = _reachOfNodes(proxies);
    if (_reachOf(concordLockdownGroup, nodes, groupsByName) == _Reach.nothing) {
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
  }
  final pins = _pinProfileRules(
    proxies: proxies,
    rawGroups: groups,
    rawRules: rules,
    ruleProviders: _downloadThroughServer(
      _extractNamedMap(config['rule-providers']),
      downloader,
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
      if (key != 'sub-rules') key: value,
    'mode': 'rule',
    if (config.containsKey('proxies')) 'proxies': proxies,
    if (providers.isNotEmpty) 'proxy-providers': providers,
    'proxy-groups': _withAppGroups(proxies, pins.groups, providers),
    'rule-providers': {...pins.ruleProviders, ...china},
    'rules': [
      ...lanRules,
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

/// Keeps a routed [config] from going out by another server where a picked one
/// left, since the Core has a group go by its first member then. What Home goes
/// by refuses until the person picks again. Home has no list for the groups
/// beside it, so those follow its pick, unless a server is dialled through them.
Map<String, dynamic> holdMissingPicks(
  Map<String, dynamic> config,
  Map<String, String> picks,
) {
  final proxies = _othersThan(concordBlockedGroup, config['proxies']);
  final groups = _othersThan(concordBlockedGroup, config['proxy-groups']);
  final groupsByName = _groupsByName(groups);
  final target = _extractStringList(
    config['rules'],
  ).map(_parseRule).where((rule) => rule.type == 'MATCH').lastOrNull?.target;
  final home = groupsByName[target]?['type'] == 'select'
      ? target!
      : concordLockdownGroup;
  final path = _pickedPath(home, picks, groupsByName);
  final tied = _dialersOf(config, groupsByName);
  _collectNames(home, groupsByName, tied);
  final server = udpCompanionsLast([
    ...proxies.where(_isServer),
  ]).firstOrNull?['name'];

  final lost = {
    for (final MapEntry(key: name, value: group) in groupsByName.entries)
      if (group['type'] == 'select' &&
          _lost(group, picks[name]) &&
          (path.contains(name) || !tied.contains(name)) &&
          // With no server yet, an unguarded group brings one in directly.
          (server != null ||
              !_takesMembersAtRuntime(group) ||
              group['empty-fallback'] == 'REJECT'))
        name,
  };
  if (lost.isEmpty) return config;
  final held = lost.intersection(path);
  final providers = _extractNamedMap(config['proxy-providers']);
  return {
    ...config,
    if (config.containsKey('proxies')) 'proxies': proxies,
    if (server != null && providers.isNotEmpty)
      'proxy-providers': {
        for (final MapEntry(:key, :value) in providers.entries)
          key: _waitsFor(held, value, groupsByName)
              ? {...value, 'proxy': server}
              : value,
      },
    'proxy-groups': [
      for (final group in groups)
        if (lost.contains(group['name']))
          {
            ...group,
            'proxies': {
              held.contains(group['name']) ? concordBlockedGroup : home,
              ..._extractStringList(group['proxies']),
            }.toList(),
          }..remove('use-position')
        else
          group,
      if (held.isNotEmpty) concordRefusingGroup,
    ],
  };
}

/// The groups [home] goes through, up to the first that lost its pick.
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

bool _lost(Map<String, dynamic> group, String? pick) =>
    pick != null &&
    pick.isNotEmpty &&
    !concordReservedProxyNames.contains(pick) &&
    !_extractStringList(group['proxies']).contains(pick);

/// Whether a nested subscription downloads through what is [held], which may be
/// waiting for a server only it brings.
bool _waitsFor(
  Set<String> held,
  Map<String, dynamic> provider,
  Map<String, Map<String, dynamic>> groupsByName,
) {
  if (provider['type'] != 'http') return false;
  final proxy = provider['proxy'];
  if (proxy is! String || proxy.isEmpty) return held.isNotEmpty;
  final reached = <String>{};
  _collectNames(proxy, groupsByName, reached);
  return reached.any(held.contains);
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
    for (final name in _dialerNames(config[key])) {
      _collectNames(name, groupsByName, dialers);
    }
  }
  return dialers;
}

Iterable<String> _dialerNames(Object? value) sync* {
  if (value is List) {
    yield* value.expand(_dialerNames);
  } else if (value is Map) {
    for (final MapEntry(:key, :value) in value.entries) {
      if ('$key'.toLowerCase().replaceAll('_', '-') == 'dialer-proxy') {
        yield '$value';
      }
      yield* _dialerNames(value);
    }
  }
}

/// What lists are downloaded through: a server where Home's own group waits for
/// one of them.
String _downloaderOf(
  List<Map<String, dynamic>> proxies,
  Map<String, Map<String, dynamic>> groupsByName,
  Map<String, Map<String, dynamic>> providers,
) {
  final server = udpCompanionsLast([...proxies.where(_isServer)]).firstOrNull;
  final names = <String>{};
  _collectNames(concordLockdownGroup, groupsByName, names);
  final waits =
      providers.isNotEmpty &&
      names.any((name) => _takesMembersAtRuntime(groupsByName[name] ?? {}));
  return waits && server != null ? '${server['name']}' : concordLockdownGroup;
}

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

Map<String, dynamic> buildLockdownDns() {
  const remoteNameservers = [
    'https://1.1.1.1/dns-query',
    'https://8.8.8.8/dns-query',
  ];
  const chinaNameservers = [
    'https://223.5.5.5/dns-query',
    'https://1.12.12.12/dns-query',
  ];
  return {
    'enable': true,
    'ipv6': false,
    'enhanced-mode': 'fake-ip',
    'fake-ip-range': '198.18.0.1/16',
    'fake-ip-filter': [
      '+.lan',
      '+.local',
      '+.localdomain',
      '+.home.arpa',
      '+.msftconnecttest.com',
      '+.msftncsi.com',
    ],
    'respect-rules': true,
    'nameserver': remoteNameservers,
    'default-nameserver': ['223.5.5.5', '119.29.29.29'],
    'proxy-server-nameserver': chinaNameservers,
    'direct-nameserver': chinaNameservers,
    'nameserver-policy': {
      for (final domain in concordSafeguardedDomains)
        '+.$domain': remoteNameservers,
    },
  };
}

Map<String, Map<String, dynamic>> _downloadThroughServer(
  Map<String, Map<String, dynamic>> providers, [
  String downloader = concordLockdownGroup,
]) {
  final result = <String, Map<String, dynamic>>{};
  for (final entry in providers.entries) {
    final copy = Map<String, dynamic>.from(entry.value);
    if (copy['type'] == 'http') {
      copy['proxy'] = downloader;
    }
    result[entry.key] = copy;
  }
  return result;
}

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

enum _Reach { nothing, reject, server }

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

/// Pins the rules that end at a server or refuse. With [dialers], groups no
/// rule reaches keep only servers too, since the Core tests what is in them.
_PinResult _pinProfileRules({
  required List<Map<String, dynamic>> proxies,
  required List<Map<String, dynamic>> rawGroups,
  required List<String> rawRules,
  required Map<String, Map<String, dynamic>> ruleProviders,
  Set<String>? dialers,
}) {
  final nodes = _reachOfNodes(proxies);
  final groupsByName = _groupsByName(rawGroups);

  var rules = rawRules;
  var catchAll = <String>[];
  final matchIndex = rules.indexWhere(
    (line) => _parseRule(line).type == 'MATCH',
  );
  if (matchIndex >= 0) {
    final parsed = _parseRule(rules[matchIndex]);
    catchAll = _defaultPath(parsed.target, groupsByName);
    rules = rules.sublist(0, matchIndex);
  }

  final pinned = <String>[];
  final usedProviders = <String>{};
  final reached = <String>{};
  if (dialers != null) {
    _collectNames(concordLockdownGroup, groupsByName, reached);
  }

  for (final line in rules) {
    final parsed = _parseRule(line);
    if (parsed.type.isEmpty ||
        parsed.type == 'SUB-RULE' ||
        _usesExternalGeoRule(parsed.type, parsed.payload) ||
        !_keepsTarget(parsed.target, catchAll, nodes, groupsByName)) {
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
      if (reached.contains(group['name']) ||
          !(dialers?.contains(group['name']) ?? true))
        _serverOnlyGroup(group, nodes, groupsByName)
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

_Reach _reachOf(
  String name,
  Map<String, _Reach> nodes,
  Map<String, Map<String, dynamic>> groups, [
  Set<String> above = const {},
]) {
  final group = groups[name];
  if (group == null) {
    return nodes[name] ?? _Reach.nothing;
  }
  if (_takesMembersAtRuntime(group)) {
    return _Reach.server;
  }
  if (above.contains(name)) {
    return _Reach.nothing;
  }
  var best = _Reach.nothing;
  for (final member in _extractStringList(group['proxies'])) {
    final r = _reachOf(member, nodes, groups, {...above, name});
    if (r == _Reach.server) return r;
    if (r.index > best.index) {
      best = r;
    }
  }
  return best;
}

List<String> _defaultPath(
  String start,
  Map<String, Map<String, dynamic>> groups,
) {
  final path = <String>[start];
  var current = start;
  while (true) {
    final group = groups[current];
    if (group == null) return path;
    final members = _extractStringList(group['proxies']);
    if (group['type'] != 'select' ||
        members.isEmpty ||
        _excludesMembers(group)) {
      return path;
    }
    current = members.first;
    if (path.contains(current)) {
      return path;
    }
    path.add(current);
  }
}

bool _keepsTarget(
  String target,
  List<String> catchAll,
  Map<String, _Reach> nodes,
  Map<String, Map<String, dynamic>> groups,
) {
  final path = _defaultPath(target, groups);
  final reach = _reachOf(path.last, nodes, groups);
  if (reach == _Reach.reject) {
    return true;
  }
  if (reach == _Reach.server) {
    return !path.any(catchAll.contains);
  }
  return false;
}

Map<String, dynamic> _serverOnlyGroup(
  Map<String, dynamic> group,
  Map<String, _Reach> nodes,
  Map<String, Map<String, dynamic>> groups,
) {
  final members = [
    for (final name in _extractStringList(group['proxies']))
      if (_reachOf(name, nodes, groups) != _Reach.nothing) name,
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

void _collectNames(
  String name,
  Map<String, Map<String, dynamic>> groups,
  Set<String> into,
) {
  if (!into.add(name)) {
    return;
  }
  for (final member in _extractStringList(groups[name]?['proxies'])) {
    _collectNames(member, groups, into);
  }
}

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

/// The Core reads a key in any case, and takes the first of two alike.
Map<String, dynamic> _foldKeys(Map<dynamic, dynamic> map) {
  final folded = <String, dynamic>{};
  map.forEach((key, value) {
    folded.putIfAbsent('$key'.toLowerCase(), () => value);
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

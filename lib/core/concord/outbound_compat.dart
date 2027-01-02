const concordServerlessTypes = <String>{
  'direct',
  'reject',
  'reject-drop',
  'rejectdrop',
  'dns',
  'pass',
  'passrule',
  'pass-rule',
  'rematch',
  'compatible',
  'myntra-udp',
};

const concordReservedProxyNames = <String>{
  'GLOBAL',
  'DIRECT',
  'REJECT',
  'REJECT-DROP',
  'PASS',
  'Myntra',
  'Myntra UDP',
  'Myntra Blocked',
  'Safeguard',
  'Myntra-Select',
};

bool isConcordServerlessType(String type) {
  return concordServerlessTypes.contains(type.toLowerCase());
}

/// Mynthe 0.1.1 leaves `ech-opts` out without a word, and the name it hides
/// would go out in the clear, so the nodes that ask for it are kept from it.
({Map<String, dynamic> config, List<String> withheld}) withholdPlainNames(
  Map<String, dynamic> config,
) {
  bool hidesName(Object? node) =>
      node is Map &&
      node.entries.any(
        (entry) =>
            '${entry.key}'.toLowerCase() == 'ech-opts' &&
            entry.value is Map &&
            '${(entry.value as Map)['enable']}'.toLowerCase() == 'true',
      );
  final lists = config['proxy-providers'];
  final groups = [
    config['proxies'],
    if (lists is Map)
      for (final list in lists.values)
        if (list is Map) list['payload'],
  ];
  final withheld = [
    for (final nodes in groups)
      if (nodes is List)
        for (final node in nodes)
          if (hidesName(node)) '${(node as Map)['name']}',
  ];
  if (withheld.isEmpty) return (config: config, withheld: withheld);
  Object? others(Object? nodes) =>
      nodes is List ? [...nodes.where((node) => !hidesName(node))] : nodes;
  return (
    config: {
      ...config,
      if (config.containsKey('proxies')) 'proxies': others(config['proxies']),
      if (lists is Map)
        'proxy-providers': {
          for (final MapEntry(:key, :value) in lists.entries)
            key as String: value is Map && value['payload'] is List
                ? {...value, 'payload': others(value['payload'])}
                : value,
        },
    },
    withheld: withheld,
  );
}

part of '../state.dart';

const reservedCustomProxyNames = {
  'DIRECT',
  'REJECT',
  'REJECT-DROP',
  'COMPATIBLE',
  'PASS',
  'PASS-RULE',
  'GLOBAL',
};

// mihomo names the links without a fragment "", -01, -02 and so on.
final _unnamedLinkPattern = RegExp(r'^(-\d+)?$');

String linkProxyName(Map<String, dynamic> definition) {
  final name = definition['name']?.toString().trim() ?? '';
  if (!_unnamedLinkPattern.hasMatch(name)) {
    return name;
  }
  return definition['server']?.toString() ?? definition['type'].toString();
}

String freeProxyName(String base, Set<String> taken) {
  var name = base;
  for (var index = 1; !taken.add(name); index++) {
    name = '$base-${index.toString().padLeft(2, '0')}';
  }
  return name;
}

bool _takesInEveryProxy(ProxyGroup group) =>
    group.includeAllProxies == true &&
    (group.filter ?? '').isEmpty &&
    (group.excludeFilter ?? '').isEmpty &&
    (group.excludeType ?? '').isEmpty;

/// What filters and providers pick is left to the Core, which fails a dial
/// that comes back to its dialer. It would follow a listed loop on every dial.
Set<String> _loopingDials(
  List<ProxyGroup> groups,
  Map<String, String> dialers,
) {
  final leads = <String, Iterable<String>>{
    for (final MapEntry(key: proxy, value: target) in dialers.entries)
      proxy: [target],
  };
  for (final group in groups) {
    leads[group.name] = [
      ...?group.proxies,
      if (_takesInEveryProxy(group)) ...dialers.keys,
    ];
  }
  final reached = <String, Set<String>>{};
  Set<String> from(String target) => reached.putIfAbsent(target, () {
    final seen = {target};
    final pending = [target];
    while (pending.isNotEmpty) {
      pending.addAll((leads[pending.removeLast()] ?? const []).where(seen.add));
    }
    return seen;
  });
  return {
    for (final MapEntry(key: proxy, value: target) in dialers.entries)
      if (from(target).contains(proxy)) proxy,
  };
}

List<Map<String, dynamic>> appProxiesPayload(
  Iterable<CustomProxy> proxies, {
  required Map<int, String> dialers,
  required List<ProxyGroup> groups,
}) {
  final listed = {for (final group in groups) ...?group.proxies};
  final used = proxies.where((proxy) => listed.contains(proxy.name)).toList();
  final chain = {for (final proxy in used) proxy.name: ?dialers[proxy.id]};
  final looping = _loopingDials(groups, chain);
  for (final name in looping) {
    commonPrint.log(
      'Dropped the dialer of $name: ${chain[name]} leads back to it',
      logLevel: LogLevel.warning,
    );
  }
  return [
    for (final proxy in used)
      switch (looping.contains(proxy.name) ? null : chain[proxy.name]) {
        final dialer? => {...proxy.definition, 'dialer-proxy': dialer},
        null => {...proxy.definition}..remove('dialer-proxy'),
      },
  ];
}

import 'package:path/path.dart' as p;

import 'inner_groups.dart';
import 'outbound_compat.dart';
import 'policy_builder.dart' show concordLockdownGroup;
import 'udp_carrier.dart' show ConcordCall;

const _sections = ['proxy-providers', 'rule-providers'];

/// The Core reads a file only by its place in [home].
Map<String, dynamic> settleConcordFiles(
  Map<String, dynamic> config, {
  required String home,
}) => {
  ...config,
  for (final section in _sections)
    if (config[section] case final Map<Object?, Object?> lists)
      section: {
        for (final MapEntry(:key, :value) in lists.entries)
          key as String: value is Map && value['path'] is String
              ? {...value, 'path': _inside(home, value['path'] as String)}
              : value,
      },
};

String _inside(String home, String path) => p.isWithin(home, path)
    ? p.posix.joinAll(p.split(p.relative(path, from: home)))
    : path;

List<String> missingConcordLists(
  Map<String, dynamic> config, {
  required String home,
  required bool Function(String path) isDownloaded,
}) => [
  if (config['proxy-providers'] case final Map<Object?, Object?> lists)
    for (final MapEntry(:key, :value) in lists.entries)
      if (value is Map && value['type'] == 'http')
        if (value['path'] case final String path
            when !isDownloaded(p.join(home, path)))
          '$key',
];

Map<String, dynamic> settleConcordFirstLists(
  Map<String, dynamic> config,
  Iterable<String> missing,
) {
  final lists = config['proxy-providers'] as Map<Object?, Object?>;
  bool isOurs(Object? proxy) =>
      proxy == null || proxy == '' || isConcordInnerGroup(proxy);
  return {
    ...config,
    'proxy-providers': {
      for (final MapEntry(:key, :value) in lists.entries)
        key as String:
            value is Map && missing.contains(key) && isOurs(value['proxy'])
            ? {...value, 'proxy': concordFirstListGroup}
            : value,
    },
    'proxy-groups': [
      ...?config['proxy-groups'] as List?,
      concordInnerGroup(concordFirstListGroup, const [
        concordLockdownGroup,
        'DIRECT',
      ]),
    ],
  };
}

/// Lets the first servers of a profile without any come directly, and nothing
/// after them. Answers whether the Core has a server.
Future<bool> syncConcordFirstLists(ConcordCall call) async {
  final snapshot = await call('proxy.groups', const {});
  final hasServer = _mapsOf(
    snapshot['nodes'],
  ).any((node) => !isConcordServerlessType('${node['type'] ?? ''}'));
  for (final group in _mapsOf(snapshot['groups'])) {
    final to = hasServer ? concordLockdownGroup : 'DIRECT';
    if (group['name'] == concordFirstListGroup && group['now'] != to) {
      await call('proxy.select', {'group': concordFirstListGroup, 'proxy': to});
    }
  }
  return hasServer;
}

Iterable<Map<Object?, Object?>> _mapsOf(Object? items) =>
    items is List ? items.whereType<Map<Object?, Object?>>() : const [];

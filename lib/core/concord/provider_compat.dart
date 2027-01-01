import 'package:path/path.dart' as p;

import 'outbound_compat.dart';

const _sections = ['proxy-providers', 'rule-providers'];

/// The Core reads a file only by its place in [home], and has a list of servers
/// wait for a server in use, which a profile with none of its own lacks.
Map<String, dynamic> settleConcordProviders(
  Map<String, dynamic> config, {
  required String home,
  required bool Function(String path) isDownloaded,
}) {
  final hasServer = _mapsOf(
    config['proxies'],
  ).any((proxy) => !isConcordServerlessType('${proxy['type'] ?? ''}'));
  return {
    ...config,
    for (final section in _sections)
      if (config[section] case final Map<Object?, Object?> lists)
        section: {
          for (final MapEntry(:key, :value) in lists.entries)
            key as String: value is! Map
                ? value
                : {
                    ...value,
                    if (value['path'] case final String path)
                      'path': _inside(home, path),
                    if (section == 'proxy-providers' &&
                        !hasServer &&
                        value['type'] == 'http' &&
                        '${value['proxy'] ?? ''}'.isEmpty &&
                        !_isDownloaded(home, value['path'], isDownloaded))
                      'proxy': 'DIRECT',
                  },
        },
  };
}

bool _isDownloaded(
  String home,
  Object? path,
  bool Function(String path) isDownloaded,
) => path is String && isDownloaded(p.join(home, path));

String _inside(String home, String path) => p.isWithin(home, path)
    ? p.posix.joinAll(p.split(p.relative(path, from: home)))
    : path;

Iterable<Map<Object?, Object?>> _mapsOf(Object? items) =>
    items is List ? items.whereType<Map<Object?, Object?>>() : const [];

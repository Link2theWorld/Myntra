import 'dart:math';

/// `REJECT` under a name no profile can guess, so that no nested node takes it.
/// Read it on the main isolate only, since any other draws its own.
final concordRefusalGroup = 'Myntra ${_randomHex()}';

final concordServersGroup = '$concordRefusalGroup servers';

final concordDownloadGroup = '$concordRefusalGroup downloads';

final concordFirstListGroup = '$concordRefusalGroup lists';

String _randomHex() {
  final random = Random.secure();
  return [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

bool isConcordInnerGroup(Object? name) =>
    '$name'.startsWith(concordRefusalGroup);

final _inner =
    '$concordRefusalGroup'
    r'(?: (?:[\da-f]{12}|servers|downloads|lists|\d+)\b)?';
final _leavingInner = RegExp('$_inner\\[(.+)\\]');
final _innerAlone = RegExp('$_inner ?');

/// What the Core says, without the names it alone was given.
String withoutConcordInnerGroups(String text) => text
    .replaceAllMapped(_leavingInner, (match) => match[1]!)
    .replaceAll(_innerAlone, '');

Map<String, dynamic> concordInnerGroup(String name, Iterable<String> members) =>
    {
      'name': name,
      'type': 'select',
      'hidden': true,
      'proxies': [...members],
    };

/// The Core fetches a rule list directly, and asks the system for names, where
/// it misses the server those name. It never misses a group made here.
final class ConcordNamedExits {
  final Set<Object?> _names;
  final String _rest;
  final String _servers;
  final _groups = <String, Map<String, dynamic>>{};

  ConcordNamedExits({
    required Set<Object?> names,
    required String rest,
    required String servers,
  }) : _names = names,
       _rest = rest,
       _servers = servers;

  Iterable<Map<String, dynamic>> get groups => _groups.values;

  String of(Object? name) {
    if (const {'DIRECT', 'REJECT', 'REJECT-DROP'}.contains(name)) {
      return '$name';
    }
    final first = name == _servers || _names.contains(name) ? '$name' : _rest;
    final group = _groups[first] ??= concordInnerGroup(
      '$concordRefusalGroup ${_groups.length}',
      {first, _servers},
    );
    return group['name'] as String;
  }

  Map<Object?, Object?> inDns(Map<Object?, Object?> dns) => {
    for (final MapEntry(:key, :value) in dns.entries)
      key: '$key'.toLowerCase().contains('nameserver') || key == 'fallback'
          ? _inServers(value)
          : value,
  };

  Object? _inServers(Object? value) => switch (value) {
    final List<Object?> items => [for (final item in items) _inServers(item)],
    final Map<Object?, Object?> map => {
      for (final MapEntry(:key, :value) in map.entries) key: _inServers(value),
    },
    final String server when server.contains('#') => _inServer(server),
    _ => value,
  };

  String _inServer(String server) {
    final at = server.indexOf('#');
    final parts = [
      for (final part in server.substring(at + 1).split('&'))
        part.trim().isEmpty || part.contains('=') ? part : of(part.trim()),
    ];
    return '${server.substring(0, at)}#${parts.join('&')}';
  }
}

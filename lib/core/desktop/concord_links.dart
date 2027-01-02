import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/string.dart';

import '../method.dart';
import 'concord_rpc.dart';

const concordLinkGroup = 'Myntra';
const _subscriptionNodePrefix = '$concordLinkGroup [node]';

Map<String, Object?> concordSubscriptionProfile(
  List<Map<String, dynamic>> proxies,
) => concordLinkProfile([
  for (final proxy in proxies)
    if (proxy['name'] case final String name
        when name == concordLinkGroup ||
            name.startsWith(_subscriptionNodePrefix))
      {
        ...proxy,
        'name':
            '$_subscriptionNodePrefix${name.substring(concordLinkGroup.length)}',
      }
    else
      proxy,
]);

Map<String, Object?> concordLinkProfile(
  List<Map<String, dynamic>> proxies, [
  Map<String, Object?> base = const {},
]) {
  final previousGroups = base['proxy-groups'] as List?;
  final group = switch (previousGroups?.singleOrNull) {
    {'name': final String name} => name,
    _ => concordLinkGroup,
  };
  return {
    'proxies': proxies,
    'proxy-groups': [
      {
        'name': group,
        'type': 'select',
        'proxies': [for (final proxy in proxies) proxy['name']],
      },
    ],
    'rules': ['MATCH,$group'],
  };
}

bool isConcordLinkProfile(Map<String, Object?> config) {
  if (config case {
    'proxies': final List proxies,
    'proxy-groups': [{'name': final String group}],
  } when group == concordLinkGroup || group.startsWith('$concordLinkGroup-')) {
    if (proxies.isEmpty ||
        proxies.any(
          (proxy) =>
              proxy is! Map<String, Object?> ||
              proxy['name'] is! String ||
              proxy['name'] == group,
        )) {
      return false;
    }
    return const DeepCollectionEquality().equals(
      config,
      concordLinkProfile(proxies.cast<Map<String, Object?>>(), config),
    );
  }
  return false;
}

Future<List<List<Map<String, dynamic>>>> decodeConcordShareLinks(
  ConcordStreamRpc rpc,
  List<String> links,
) async {
  final result = await rpc.call('convert.decodeLinks', {'lines': links});
  return normalizeConcordLinks(links, result['results'] as List);
}

List<List<Map<String, dynamic>>> normalizeConcordLinks(
  List<String> links,
  List<dynamic> results,
) {
  if (results.length != links.length) {
    throw const FormatException('Unexpected Concord link results');
  }
  return [
    for (final (index, line) in results.indexed)
      if (_readProxyLink(links[index]) case final proxy?)
        [proxy]
      else
        (line as List).cast<Map<String, dynamic>>(),
  ];
}

/// Mynthe 0.1.2 drops a link it does not read without a word, so here the link
/// stays, as a node that the Core skips and tells of.
Future<List<Map<String, dynamic>>> convertConcordSubscription(
  ConcordStreamRpc rpc,
  String path,
) async {
  final text = utf8.decode(
    await File(path).readAsBytes(),
    allowMalformed: true,
  );
  final links = _linksOf(text) ?? _linksOf(_plainList(text));
  if (links == null) {
    final converted = await rpc.call('convert.subscription', {
      'profile': {'path': path},
    });
    return _namedApart(converted['proxies'] as List);
  }
  final nodes = await decodeConcordShareLinks(rpc, links);
  if (nodes.every((line) => line.isEmpty)) {
    throw const CoreMethodException(
      code: 'no_supported_nodes',
      message: 'The Core supports none of the links of this subscription',
    );
  }
  return _namedApart([
    for (final (index, line) in nodes.indexed)
      if (line.isEmpty && links[index].isShareLink)
        _unreadNode(links[index])
      else
        ...line,
  ]);
}

final _siteAddress = RegExp(r'^https?://[^:@#]*$', caseSensitive: false);

List<String>? _linksOf(String text) {
  final lines = [
    for (final line in const LineSplitter().convert(text))
      if (line.trim() case final link
          when link.isNotEmpty && !_siteAddress.hasMatch(link))
        link,
  ];
  return lines.any((line) => line.isShareLink || _readProxyLink(line) != null)
      ? lines
      : null;
}

String _plainList(String text) {
  try {
    return utf8.decode(
      base64.decode(base64.normalize(text.replaceAll(RegExp(r'\s'), ''))),
      allowMalformed: true,
    );
  } on FormatException {
    return '';
  }
}

/// 5.2.0 refuses a whole profile over a node of a kind it knows but cannot read.
Map<String, dynamic> _unreadNode(String link) {
  final kind = link.substring(0, link.indexOf('://') + 3).toLowerCase();
  final hash = link.indexOf('#');
  final name = hash < 0 ? '' : _unescaped(link.substring(hash + 1)).trim();
  return {'name': name.isEmpty ? kind : name, 'type': kind};
}

String _unescaped(String text) {
  try {
    return Uri.decodeComponent(text);
  } on FormatException {
    return text;
  } on ArgumentError {
    return text;
  }
}

/// The Core keeps one node of a name. 5.2.0 numbered the others like this.
List<Map<String, dynamic>> _namedApart(List<dynamic> nodes) {
  final taken = <String>{};
  return [
    for (final node in nodes.cast<Map<String, dynamic>>())
      {...node, 'name': _freeName('${node['name']}', taken)},
  ];
}

String _freeName(String base, Set<String> taken) {
  var name = base;
  for (var index = 1; !taken.add(name); index++) {
    name = '$base-${'$index'.padLeft(2, '0')}';
  }
  return name;
}

/// One link for each of [proxies], empty for what has none.
Future<List<String>> encodeConcordShareLinks(
  ConcordStreamRpc rpc,
  List<Map<String, dynamic>> proxies,
) async {
  final others = [
    for (final proxy in proxies)
      if (!_isLinkedHere(proxy)) proxy,
  ];
  Future<List<String>> encode(List<Map<String, dynamic>> proxies) async => [
    if (proxies.isNotEmpty)
      ...((await rpc.call('convert.encodeLinks', {'proxies': proxies}))['links']
              as List)
          .cast<String>(),
  ];
  var links = await encode(others);
  if (links.length != others.length) {
    // The Core leaves out what it has no link for without saying which.
    links = [
      for (final proxy in others) (await encode([proxy])).firstOrNull ?? '',
    ];
  }
  final left = links.iterator;
  return [
    for (final proxy in proxies)
      _isLinkedHere(proxy)
          ? _writeProxyLink(proxy)
          : (left..moveNext()).current,
  ];
}

/// Mynthe 0.1.2 runs these but neither reads nor writes their links.
bool _isLinkedHere(Map<String, dynamic> proxy) =>
    const {'http', 'socks5'}.contains(proxy['type']);

Map<String, dynamic>? _readProxyLink(String link) {
  final uri = Uri.tryParse(link.trim());
  final type = switch (uri?.scheme) {
    'http' || 'https' => 'http',
    'socks' || 'socks5' || 'socks5h' => 'socks5',
    _ => null,
  };
  // With a path it is the address of a subscription.
  if (uri == null ||
      type == null ||
      uri.host.isEmpty ||
      uri.port < 1 ||
      uri.port > 65535 ||
      uri.path.length > 1 ||
      uri.hasQuery) {
    return null;
  }
  try {
    final login = _readLogin(uri.userInfo);
    return {
      'name': uri.hasFragment
          ? Uri.decodeComponent(uri.fragment)
          : '${uri.host}:${uri.port}',
      'type': type,
      'server': uri.host,
      'port': '${uri.port}',
      if (login != null) ...{'username': login.$1, 'password': login.$2},
      if (uri.scheme == 'https') 'tls': true,
    };
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

/// v2rayN writes the two in base64 as one.
(String, String)? _readLogin(String userInfo) {
  if (userInfo.isEmpty) return null;
  final (text, decode) = userInfo.contains(':')
      ? (userInfo, Uri.decodeComponent)
      : (_plainLogin(Uri.decodeComponent(userInfo)), (String part) => part);
  final colon = text.indexOf(':');
  return colon < 0
      ? (decode(text), '')
      : (decode(text.substring(0, colon)), decode(text.substring(colon + 1)));
}

String _plainLogin(String text) {
  try {
    final plain = utf8.decode(base64.decode(base64.normalize(text)));
    return plain.contains(':') ? plain : text;
  } on FormatException {
    return text;
  }
}

String _writeProxyLink(Map<String, dynamic> proxy) {
  final port = int.tryParse('${proxy['port']}');
  final server = '${proxy['server'] ?? ''}';
  if (port == null || server.isEmpty) return '';
  final username = '${proxy['username'] ?? ''}';
  return Uri(
    scheme: proxy['type'] == 'socks5'
        ? 'socks5'
        : proxy['tls'] == true
        ? 'https'
        : 'http',
    userInfo: username.isEmpty
        ? ''
        : '${Uri.encodeComponent(username)}:'
              '${Uri.encodeComponent('${proxy['password'] ?? ''}')}',
    host: server,
    port: port,
    fragment: '${proxy['name']}',
  ).toString();
}

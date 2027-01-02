import 'dart:convert';

import 'package:collection/collection.dart';

import 'concord_rpc.dart';
import 'concord_session_rpc.dart';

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
  ConcordRpc rpc,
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

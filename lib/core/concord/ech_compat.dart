const _yes = {'true', 'yes', 'on', '1'};
const _no = {'null', '', 'false', 'no', 'off', '0'};

String _plain(Object? value) => '$value'.trim().toLowerCase();

bool _asks(Object? ech) =>
    !_no.contains(_plain(ech is Map ? ech['enable'] : ech));

bool asksToHideName(Map<String, dynamic> node) => [
  node,
  node['plugin-opts'],
].any((options) => options is Map && _asks(options['ech-opts']));

bool _isHidden(Map<String, dynamic> node) {
  final type = _plain(node['type']);
  final options = type == 'ss' ? node['plugin-opts'] : node;
  if (options is! Map) return false;
  final ech = options['ech-opts'];
  return ech is Map &&
      _yes.contains(_plain(ech['enable'])) &&
      (type == 'trojan' || _yes.contains(_plain(options['tls']))) &&
      (type != 'ss' || _plain(node['plugin']) == 'v2ray-plugin');
}

/// Gives a node whose name the Core would tell, saying nothing, a type it skips.
Map<String, dynamic> skipToldName(Map<String, dynamic> node) =>
    asksToHideName(node) && !_isHidden(node) ? {...node, 'type': 'ech'} : node;

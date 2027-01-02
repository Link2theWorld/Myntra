const _doors = {'DEFAULT-MIXED', 'DEFAULT-HTTP', 'DEFAULT-SOCKS'};
final _plainName = RegExp(r'^[^\s,/()]([^,/()]*[^\s,/()])?$');
final _plainTarget = RegExp(r'^[^\s,]([^,]*[^\s,])?$');

/// The Core sends what a listener takes by the rules of everyone, whatever its
/// own `proxy` and `rule` say. [rules] say it instead, ahead of any other.
({List<Map<String, dynamic>> listeners, List<String> rules})
settleConcordListeners(
  List<Map<String, dynamic>> listeners, {
  required Set<Object?> subRules,
  String? server,
}) {
  final names = [for (final item in listeners) '${item['name'] ?? ''}'];
  bool isTold(String name) =>
      _plainName.hasMatch(name) &&
      !_doors.contains(name) &&
      names.where((other) => other == name).length == 1;
  final settled = <Map<String, dynamic>>[];
  final rules = <String>[];
  for (final (index, item) in listeners.indexed) {
    final proxy = '${item['proxy'] ?? ''}';
    final rule = '${item['rule'] ?? ''}';
    if (proxy.isEmpty && rule.isEmpty) {
      settled.add(item);
      continue;
    }
    var name = names[index];
    for (var i = index; !isTold(name); i += listeners.length) {
      name = 'listener-$i';
      names[index] = name;
    }
    settled.add(
      {...item, 'name': name}
        ..remove('proxy')
        ..remove('rule'),
    );
    if (proxy.isEmpty &&
        server == null &&
        subRules.contains(rule) &&
        _plainName.hasMatch(rule)) {
      rules.add('SUB-RULE,(IN-NAME,$name),$rule');
    }
    final exit = proxy.isNotEmpty ? proxy : server ?? 'REJECT';
    rules.add('IN-NAME,$name,${_isTarget(exit) ? exit : 'REJECT'}');
  }
  return (listeners: settled, rules: rules);
}

bool _isTarget(String name) =>
    _plainTarget.hasMatch(name) && !const {'PASS', 'COMPATIBLE'}.contains(name);

import '../concord/outbound_compat.dart';
import '../concord/policy_builder.dart';
import '../method.dart';
import 'concord_session_rpc.dart';
import 'mynthe_0_1_1.dart';

/// The Core takes a node it cannot run out of every group and refuses what
/// still names it. `code` is stable across its releases, unlike the message.
const _skippedNode = 'proxy_quarantined';
const _groupCodes = {
  'group_members_dropped',
  'group_refused',
  'group_default_ignored',
};

const _droppedLists = {'rule_set_dropped', 'proxy_list_dropped'};
const _unfetchedLists = {
  'rule_set_download_refused',
  'proxy_list_download_refused',
};

const _providerSources = {'http', 'file'};

/// The Core says so of these as well, though it does as they ask.
final _passingRule = RegExp(r',\s*(PASS|COMPATIBLE)\s*(,|$)');

final class ConcordShortfalls {
  final List<String> skippedNodes;

  /// The nodes kept from it, whose ECH it would leave out without a word.
  final List<String> withheldNodes;

  final List<String> checkedNodes;

  final List<String> skippedLists;

  final List<String> droppedLists;

  /// The lists whose download goes through a server that is not there.
  final List<String> unfetchedLists;

  final List<String> waitingLists;

  /// Whether a rule the Core cannot follow may have it refuse what would leave
  /// directly.
  final bool refusesByRule;

  const ConcordShortfalls({
    this.skippedNodes = const [],
    this.withheldNodes = const [],
    this.checkedNodes = const [],
    this.skippedLists = const [],
    this.droppedLists = const [],
    this.unfetchedLists = const [],
    this.waitingLists = const [],
    this.refusesByRule = false,
  });

  ConcordShortfalls waitingFor(List<String> lists) => ConcordShortfalls(
    skippedNodes: skippedNodes,
    withheldNodes: withheldNodes,
    checkedNodes: checkedNodes,
    skippedLists: skippedLists,
    droppedLists: droppedLists,
    unfetchedLists: unfetchedLists,
    waitingLists: lists,
    refusesByRule: refusesByRule,
  );
}

final class ConcordApplyReport {
  final List<String> skippedNodes;

  final List<String> checkedNodes;

  final List<String> droppedLists;

  final List<String> unfetchedLists;

  final Set<String> thinnedGroups;

  /// What else the Core changed or left out, and the server list it says so of.
  final List<({String? list, String message})> _changes;

  final int _changedRules;

  final List<String> notes;

  const ConcordApplyReport._({
    required this.skippedNodes,
    required this.checkedNodes,
    required this.droppedLists,
    required this.unfetchedLists,
    required this.thinnedGroups,
    required this.notes,
    required List<({String? list, String message})> changes,
    required int changedRules,
  }) : _changes = changes,
       _changedRules = changedRules;

  bool refusesByRuleIn(Map<String, dynamic> config) =>
      _changedRules >
      (config['rules'] as List? ?? const [])
          .where((rule) => _passingRule.hasMatch('$rule'))
          .length;

  List<String> skippedListsOf(Map<String, dynamic> config) {
    final lists = config['proxy-providers'] as Map? ?? const {};
    return [
      for (final (:list, :message) in _changes)
        if (lists.containsKey(list)) message,
    ];
  }

  factory ConcordApplyReport.read(ConcordJson result) {
    final skipped = <String>[];
    final checked = <String>[];
    final dropped = <String>[];
    final unfetched = <String>[];
    final thinned = <String>{};
    final refused = <String>[];
    final notes = <String>[];
    final changes = <({String? list, String message})>[];
    var changedRules = 0;
    for (final warning in (result['warnings'] as List).cast<ConcordJson>()) {
      final path = '${warning['path']}';
      final message = '${warning['message']}';
      final name = switch (warning['subject']) {
        {'name': final String name} => name,
        _ => path.substring(path.indexOf('.') + 1),
      };
      final code = mynthe011WarningCode(warning) ?? warning['code'];
      if (warning['level'] != 'warning') {
        notes.add(message);
        if (code == checkedNodeCode) {
          checked.add(name);
        } else if (code == directRuleSetCode) {
          refused.add(message);
        } else if (_droppedLists.contains(code)) {
          dropped.add(name);
        } else if (_unfetchedLists.contains(code)) {
          unfetched.add(name);
        } else if (_serverListOf(warning) case final list?) {
          changes.add((list: list, message: message));
        } else if (warning['subject'] case {'kind': 'rule'}) {
          changedRules++;
        }
        continue;
      }
      if (code == _skippedNode) {
        skipped.add(name);
      } else if (_groupCodes.contains(code)) {
        thinned.add(path.replaceFirst('proxy-groups.', ''));
      } else {
        refused.add('$path: $message');
      }
    }
    if (refused.isNotEmpty) throw _unsupported(refused.join('\n'));
    return ConcordApplyReport._(
      skippedNodes: List.unmodifiable(skipped),
      checkedNodes: List.unmodifiable(checked),
      droppedLists: List.unmodifiable(dropped),
      unfetchedLists: List.unmodifiable(unfetched),
      thinnedGroups: Set.unmodifiable(thinned),
      notes: List.unmodifiable(notes),
      changes: List.unmodifiable(changes),
      changedRules: changedRules,
    );
  }

  /// 0.1.1 calls a server list a `config`, later releases a `provider`.
  static String? _serverListOf(ConcordJson warning) => switch (warning) {
    {'subject': {'kind': 'config', 'name': final String name}} => name,
    {
      'subject': {'kind': 'provider', 'name': final String name},
      'path': final String path,
    }
        when path.startsWith('proxy-providers.') =>
      name,
    _ => null,
  };

  void requireServer(
    Map<String, dynamic> config, {
    List<String> withheld = const [],
  }) {
    if (skippedNodes.isEmpty && withheld.isEmpty) return;
    final providers = config['proxy-providers'] as Map? ?? const {};
    final servers = [
      for (final nodes in [
        config['proxies'],
        for (final provider in providers.values)
          if (provider is Map) provider['payload'],
      ])
        for (final node in (nodes as List? ?? const []).whereType<Map>())
          if (!isConcordServerlessType('${node['type']}')) '${node['name']}',
    ];
    if (servers.any((name) => !skippedNodes.contains(name)) ||
        providers.values.any(
          (provider) =>
              provider is Map && _providerSources.contains(provider['type']),
        )) {
      return;
    }
    throw const CoreMethodException(
      code: 'no_supported_nodes',
      message: 'The Core supports none of the nodes this profile lists',
    );
  }

  /// The Core sends a group it emptied out directly, unless told otherwise. In
  /// a [guarded] run every group but the one the rules end at was told to refuse.
  void requireNoDirect(
    ConcordJson snapshot,
    Map<String, String> selection, {
    required bool guarded,
  }) {
    final types = {
      for (final node in (snapshot['nodes'] as List? ?? const []).cast<Map>())
        node['name']: '${node['type']}',
    };
    final groups = {
      for (final group in (snapshot['groups'] as List? ?? const []).cast<Map>())
        group['name']: group,
    };
    Object? endOf(Object? name) {
      final seen = <Object?>{};
      var end = name;
      while (seen.add(end)) {
        end = groups[end]?['now'] ?? end;
      }
      return end;
    }

    bool direct(Object? name) {
      final end = endOf(name);
      final type = types[end] ?? '$end';
      return isConcordServerlessType(type) &&
          !type.toLowerCase().startsWith('reject');
    }

    for (final group in groups.values) {
      final name = group['name'];
      if (!thinnedGroups.contains(name) ||
          guarded && name != concordLockdownGroup) {
        continue;
      }
      final now = group['now'];
      final all = group['all'] as List? ?? const [];
      if (now == null
          ? all.isNotEmpty && all.every(direct)
          : direct(now) && selection[name] != now) {
        throw _unsupported(
          'proxy-groups.$name: goes out directly without its unsupported nodes',
        );
      }
    }
  }
}

CoreMethodException _unsupported(String message) =>
    CoreMethodException(code: 'unsupported_profile', message: message);

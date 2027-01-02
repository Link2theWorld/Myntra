import '../concord/outbound_compat.dart';
import '../concord/policy_builder.dart';
import '../method.dart';
import 'concord_session_rpc.dart';

/// The Core takes a node it cannot run out of every group and refuses what
/// still names it. `code` is stable across its releases, unlike the message.
const _skippedNode = 'proxy_quarantined';
const _groupCodes = {
  'group_members_dropped',
  'group_refused',
  'group_default_ignored',
};

const _dropped = {'rule_set_dropped', 'proxy_list_dropped', 'group_dropped'};
const _unfetchedList = 'proxy_list_download_refused';
const _unfetchedRuleSet = 'rule_set_download_refused';
const _refusedResolver = 'resolver_refused';

const _changed = 'config_changed';

const _providerSources = {'http', 'file'};

/// The Core says so of these as well, though it does as they ask.
final _passingRule = RegExp(r',\s*(PASS|COMPATIBLE)\s*(,|$)');

final class ConcordShortfalls {
  final List<String> skippedNodes;

  final List<String> droppedLists;

  /// What the Core says of each server list it took another way than written.
  final List<String> changedLists;

  /// The lists whose download goes through a server that is not there.
  final List<String> unfetchedLists;

  final List<String> unfetchedRuleSets;

  /// The settings whose DNS servers go through a server that is not there.
  final List<String> refusedResolvers;

  final List<String> waitingLists;

  /// Whether a rule the Core cannot follow may have it refuse what would leave
  /// directly.
  final bool refusesByRule;

  const ConcordShortfalls({
    this.skippedNodes = const [],
    this.droppedLists = const [],
    this.changedLists = const [],
    this.unfetchedLists = const [],
    this.unfetchedRuleSets = const [],
    this.refusedResolvers = const [],
    this.waitingLists = const [],
    this.refusesByRule = false,
  });

  ConcordShortfalls waitingFor(List<String> lists) => ConcordShortfalls(
    skippedNodes: skippedNodes,
    droppedLists: droppedLists,
    changedLists: changedLists,
    unfetchedLists: unfetchedLists,
    unfetchedRuleSets: unfetchedRuleSets,
    refusedResolvers: refusedResolvers,
    waitingLists: lists,
    refusesByRule: refusesByRule,
  );
}

final class ConcordApplyReport {
  final ConcordShortfalls shortfalls;

  final Set<String> thinnedGroups;

  final List<String> notes;

  const ConcordApplyReport._(this.shortfalls, this.thinnedGroups, this.notes);

  factory ConcordApplyReport.read(
    ConcordJson result,
    Map<String, dynamic> config,
  ) {
    final skipped = <String>[];
    final dropped = <String>[];
    final changed = <String>[];
    final unfetched = <String>[];
    final ruleSets = <String>[];
    final resolvers = <String>{};
    final thinned = <String>{};
    final refused = <String>[];
    final notes = <String>[];
    var changedRules = 0;
    for (final warning in (result['warnings'] as List).cast<ConcordJson>()) {
      final path = '${warning['path']}';
      final message = '${warning['message']}';
      final name = switch (warning['subject']) {
        {'name': final String name} => name,
        _ => path.substring(path.indexOf('.') + 1),
      };
      final code = warning['code'];
      if (warning['level'] != 'warning') {
        notes.add(message);
        if (_dropped.contains(code)) {
          dropped.add(name);
        } else if (code == _unfetchedList) {
          unfetched.add(name);
        } else if (code == _unfetchedRuleSet) {
          ruleSets.add(name);
        } else if (code == _refusedResolver) {
          resolvers.add(name);
        } else if (code == _changed && path.startsWith('proxy-providers.')) {
          changed.add(message);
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
      ConcordShortfalls(
        skippedNodes: List.unmodifiable(skipped),
        droppedLists: List.unmodifiable(dropped),
        changedLists: List.unmodifiable(changed),
        unfetchedLists: List.unmodifiable(unfetched),
        unfetchedRuleSets: List.unmodifiable(ruleSets),
        refusedResolvers: List.unmodifiable(resolvers),
        refusesByRule:
            changedRules >
            (config['rules'] as List? ?? const [])
                .where((rule) => _passingRule.hasMatch('$rule'))
                .length,
      ),
      Set.unmodifiable(thinned),
      List.unmodifiable(notes),
    );
  }

  void requireServer(Map<String, dynamic> config) {
    final skippedNodes = shortfalls.skippedNodes;
    if (skippedNodes.isEmpty) return;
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

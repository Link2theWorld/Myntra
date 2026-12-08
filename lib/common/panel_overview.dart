import 'package:collection/collection.dart';
import 'package:fl_clash/models/models.dart';

/// Automatic restarts in the last hour from which Xray counts as restarting
/// often.
const panelRestartsOften = 3;

const _hostKinds = {'disk', 'memory', 'load'};

/// Why a server needs attention, the most serious first.
enum PanelServerIssueKind {
  unreachable,
  xrayMissing,
  xrayStopped,
  xrayRestarting,
  ipBlocked,
  portBlocked,
  linesDown,
  hostDanger,
}

/// [lines] names the lines a reachability verdict covers, [host] the host
/// readings past the danger line, and [error] why the panel did not answer.
class PanelServerIssue {
  const PanelServerIssue(
    this.kind, {
    this.lines = const [],
    this.host = const [],
    this.error,
  });

  final PanelServerIssueKind kind;
  final List<String> lines;
  final List<PanelHostIssue> host;
  final Object? error;
}

const _verdicts = [
  (PanelServerIssueKind.ipBlocked, 'ip_blocked'),
  (PanelServerIssueKind.portBlocked, 'port_blocked'),
  (PanelServerIssueKind.linesDown, 'down'),
];

List<PanelHostIssue> _hostIssues(PanelHostHealth? host, String level) => [
  for (final issue in host?.issues ?? const <PanelHostIssue>[])
    if (issue.level == level && _hostKinds.contains(issue.kind)) issue,
];

/// At most two reasons, in the order of [PanelServerIssueKind]; a panel that
/// did not answer has that one alone. Reachability counts only while its
/// check is on and set up, as a turned off check keeps its last verdicts.
List<PanelServerIssue> panelServerIssues({
  Object? error,
  PanelEngine? engine,
  PanelReachStatus? reach,
  PanelHostHealth? host,
}) {
  if (error != null) {
    return [PanelServerIssue(PanelServerIssueKind.unreachable, error: error)];
  }
  final targets = reach != null && reach.enabled && reach.configured
      ? reach.targets
      : const <PanelReachTarget>[];
  List<String> linesWith(String verdict) => [
    for (final target in targets)
      if (target.verdict == verdict)
        target.lineName.isEmpty ? '#${target.lineId}' : target.lineName,
  ];
  final danger = _hostIssues(host, 'danger');
  final issues = [
    if (engine != null && !engine.running)
      PanelServerIssue(
        engine.binaryFound
            ? PanelServerIssueKind.xrayStopped
            : PanelServerIssueKind.xrayMissing,
      ),
    if (engine != null && engine.recentRestarts >= panelRestartsOften)
      const PanelServerIssue(PanelServerIssueKind.xrayRestarting),
    for (final (kind, verdict) in _verdicts)
      if (linesWith(verdict) case final lines when lines.isNotEmpty)
        PanelServerIssue(kind, lines: lines),
    if (danger.isNotEmpty)
      PanelServerIssue(PanelServerIssueKind.hostDanger, host: danger),
  ];
  return issues.take(2).toList();
}

/// Host readings past the warning line but not the danger one.
List<PanelHostIssue> panelHostWarnings(PanelHostHealth? host) =>
    _hostIssues(host, 'warn');

/// [name] is "" for the servers in no group.
typedef PanelServerGroup = ({String name, List<PanelServer> servers});

/// Groups by name with the servers in no group last, each in the list's
/// order; a group nobody is in is not there.
List<PanelServerGroup> groupPanelServers(List<PanelServer> servers) {
  final byGroup = <String, List<PanelServer>>{};
  for (final server in servers) {
    (byGroup[server.group] ??= []).add(server);
  }
  return [
    for (final name in panelServerGroupNames(servers))
      (name: name, servers: byGroup[name]!),
    if (byGroup[''] case final ungrouped?) (name: '', servers: ungrouped),
  ];
}

List<String> panelServerGroupNames(List<PanelServer> servers) => {
  for (final server in servers)
    if (server.group.isNotEmpty) server.group,
}.sorted(compareAsciiLowerCaseNatural);

typedef PanelServerVisitor = ({PanelServer server, PanelVisitor visitor});

enum PanelVisitorSort { lastActive, usage }

int _activityRank(PanelVisitor visitor) => switch (visitor) {
  PanelVisitor(reportsLastActive: false) => 2,
  PanelVisitor(lastActiveAt: null) => 1,
  _ => 0,
};

int _byUsage(PanelServerVisitor a, PanelServerVisitor b) =>
    b.visitor.used.compareTo(a.visitor.used);

int _byActivity(PanelServerVisitor a, PanelServerVisitor b) {
  final rank = _activityRank(a.visitor) - _activityRank(b.visitor);
  if (rank != 0) {
    return rank;
  }
  final (aAt, bAt) = (a.visitor.lastActiveAt, b.visitor.lastActiveAt);
  return aAt == null || bAt == null ? 0 : bAt.compareTo(aAt);
}

/// The most recently active first, then those never seen, then those of
/// panels too old to tell; or the most data used first. Ties keep their
/// order.
List<PanelServerVisitor> sortPanelVisitors(
  Iterable<PanelServerVisitor> visitors,
  PanelVisitorSort sort,
) {
  final sorted = visitors.toList();
  mergeSort(
    sorted,
    compare: switch (sort) {
      PanelVisitorSort.lastActive => _byActivity,
      PanelVisitorSort.usage => _byUsage,
    },
  );
  return sorted;
}

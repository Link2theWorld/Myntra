import 'package:fl_clash/common/panel_client.dart';
import 'package:fl_clash/common/panel_overview.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/providers/panel_admin.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'generated/panel_overview.g.dart';

Duration? _noRetry(int retryCount, Object error) => null;

/// Null from a panel too old to report on its host.
@Riverpod(retry: _noRetry)
Future<PanelHostHealth?> panelHostHealth(Ref ref, String id) async {
  final api = await ref.watch(panelApiProvider(id).future);
  try {
    return await api.hostHealth();
  } on PanelException catch (error) {
    if (error.isOutdated) {
      return null;
    }
    rethrow;
  }
}

/// A server as the list shows it: [overview] is null while the panel does
/// not answer, and any of [issues] turns its row red.
class PanelServerCheck {
  const PanelServerCheck({
    this.overview,
    this.issues = const [],
    this.warnings = const [],
  });

  final PanelOverview? overview;
  final List<PanelServerIssue> issues;
  final List<PanelHostIssue> warnings;

  bool get needsAttention => issues.isNotEmpty;
}

/// Null until the panel first answers or fails to. A reload keeps the last
/// result, so a row never blinks while it is asked again.
@riverpod
PanelServerCheck? panelServerCheck(Ref ref, String id) {
  final overview = ref.watch(panelOverviewProvider(id));
  if (overview.error case final error?) {
    return PanelServerCheck(issues: panelServerIssues(error: error));
  }
  final value = overview.value;
  if (value == null) {
    return null;
  }
  final host = ref.watch(panelHostHealthProvider(id)).value;
  return PanelServerCheck(
    overview: value,
    issues: panelServerIssues(
      engine: value.engine,
      reach: ref.watch(panelReachStatusProvider(id)).value,
      host: host,
    ),
    warnings: panelHostWarnings(host),
  );
}

/// Counts only the servers that have answered or failed to.
@riverpod
({int ok, int attention}) panelServersSummary(Ref ref) {
  var ok = 0;
  var attention = 0;
  for (final server in ref.watch(panelServersProvider)) {
    final check = ref.watch(panelServerCheckProvider(server.id));
    if (check == null) {
      continue;
    }
    if (check.needsAttention) {
      attention++;
    } else {
      ok++;
    }
  }
  return (ok: ok, attention: attention);
}

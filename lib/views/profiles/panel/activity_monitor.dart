import 'dart:async';
import 'dart:math' as math;
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/panel/common.dart';
import 'package:fl_clash/views/profiles/panel/host_readings.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _pollInterval = Duration(seconds: 2);
const _capacity = 90;

typedef _Sample = ({
  double cpu,
  double memory,
  double disk,
  double up,
  double down,
  PanelHostHealth? host,
});

/// The server's activity over the last few minutes. The view itself polls so
/// closing the window stops the fast rhythm; while minimized its TickerMode
/// and page activity keep a tick from reaching the server.
class PanelActivityMonitorView extends ConsumerStatefulWidget {
  const PanelActivityMonitorView({super.key, required this.serverId});

  final String serverId;

  @override
  ConsumerState<PanelActivityMonitorView> createState() =>
      _PanelActivityMonitorViewState();
}

class _PanelActivityMonitorViewState
    extends ConsumerState<PanelActivityMonitorView> {
  Timer? _timer;
  final _samples = <_Sample>[];
  var _revision = 0;
  var _asking = false;
  Object? _error;
  int? _lastUp;
  int? _lastDown;
  DateTime? _lastStatusAt;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(_pollInterval, (_) => _sample());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_sample());
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  bool get _visible =>
      TickerMode.valuesOf(context).enabled &&
      PageActivityScope.isActiveOf(context);

  Future<void> _sample() async {
    if (_asking || !mounted || !_visible) {
      return;
    }
    _asking = true;
    try {
      final api = await ref.read(panelApiProvider(widget.serverId).future);
      final results = await Future.wait<Object>([
        api.hostHealth(),
        api.status(),
      ]);
      if (!mounted) {
        return;
      }
      final host = results[0] as PanelHostHealth;
      final status = results[1] as PanelStatus;
      final now = DateTime.now();
      var up = 0.0;
      var down = 0.0;
      final elapsed = _lastStatusAt == null
          ? 0.0
          : now.difference(_lastStatusAt!).inMilliseconds / 1000;
      if (_lastUp != null && elapsed > 0) {
        up = math.max(0, status.totalUp - _lastUp!) / elapsed;
        down = math.max(0, status.totalDown - _lastDown!) / elapsed;
      }
      _lastUp = status.totalUp;
      _lastDown = status.totalDown;
      _lastStatusAt = now;
      setState(() {
        _error = null;
        _samples.add((
          cpu: panelHostCpuPercent(host) ?? 0,
          memory: panelHostMemoryPercent(host) ?? 0,
          disk: panelHostDiskPercent(host),
          up: up,
          down: down,
          host: host,
        ));
        if (_samples.length > _capacity) {
          _samples.removeAt(0);
        }
        _revision++;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = error);
      }
    } finally {
      _asking = false;
    }
  }

  List<double> _values(double Function(_Sample sample) of) => [
    for (final sample in _samples) of(sample),
  ];

  String _trafficRate(double value) => '${value.round().traffic.show}/s';

  Widget _chart({
    required String title,
    required String value,
    required List<double> values,
    required Color color,
    double minScale = 100,
  }) {
    final colorScheme = context.colorScheme;
    return Container(
      height: 150,
      padding: const EdgeInsets.all(16),
      decoration: ShapeDecoration(
        color: SurfaceLevel.card.colorOf(colorScheme),
        shape: AppShape.all(AppCorner.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: AppTextStyle.emphasis)),
              Text(value, style: AppTextStyle.emphasis),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ClipRSuperellipse(
              borderRadius: AppRadius.all(AppCorner.sm),
              child: LineChart(
                values: values,
                revision: _revision,
                capacity: _capacity,
                minScale: minScale,
                baselineRatio: 1,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final latest = _samples.lastOrNull;
    final host = latest?.host;
    return PanelBackdrop(
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                userFacingErrorMessage(_error!, l),
                style: TextStyle(color: colorScheme.error),
              ),
            ),
          _chart(
            title: 'CPU',
            value: '${(latest?.cpu ?? 0).round()}%',
            values: _values((sample) => sample.cpu),
            color: colorScheme.primary,
          ),
          const SizedBox(height: 12),
          _chart(
            title: l.panelHostMemory,
            value: '${(latest?.memory ?? 0).round()}%',
            values: _values((sample) => sample.memory),
            color: colorScheme.warning,
          ),
          const SizedBox(height: 12),
          _chart(
            title: l.panelHostDisks,
            value: '${(latest?.disk ?? 0).round()}%',
            values: _values((sample) => sample.disk),
            color: colorScheme.error,
          ),
          const SizedBox(height: 12),
          _chart(
            title: l.network,
            value:
                '↑ ${_trafficRate(latest?.up ?? 0)}  ↓ ${_trafficRate(latest?.down ?? 0)}',
            values: _values((sample) => sample.up + sample.down),
            color: colorScheme.success,
            minScale: 1024,
          ),
          if (host != null && host.issues.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(l.panelHost, style: AppTextStyle.emphasis),
            const SizedBox(height: 8),
            for (final issue in host.issues)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  spacing: 8,
                  children: [
                    GlyphIcon(
                      issue.level == 'danger'
                          ? AppGlyphs.error
                          : AppGlyphs.warning,
                      size: 16,
                      color: issue.level == 'danger'
                          ? colorScheme.error
                          : colorScheme.warning,
                    ),
                    Expanded(child: Text(panelHostIssueTitle(l, issue))),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

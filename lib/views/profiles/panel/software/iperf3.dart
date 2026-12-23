import 'package:fl_clash/views/profiles/panel/software/window.dart';
import 'package:flutter/widgets.dart';

class PanelIperf3Window extends StatelessWidget {
  const PanelIperf3Window({
    super.key,
    required this.serverId,
    this.onOpenTerminal,
  });

  final String serverId;
  final ValueChanged<String>? onOpenTerminal;

  @override
  Widget build(BuildContext context) {
    return PanelSoftwareWindow(
      serverId: serverId,
      appId: 'iperf3',
      onOpenTerminal: onOpenTerminal,
    );
  }
}

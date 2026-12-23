import 'package:fl_clash/views/profiles/panel/software/window.dart';
import 'package:flutter/widgets.dart';

class PanelProcessesWindow extends StatelessWidget {
  const PanelProcessesWindow({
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
      appId: 'htop',
      onOpenTerminal: onOpenTerminal,
    );
  }
}

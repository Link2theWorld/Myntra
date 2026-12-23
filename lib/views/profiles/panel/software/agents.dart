import 'package:fl_clash/views/profiles/panel/software/window.dart';
import 'package:flutter/widgets.dart';

class PanelAgentWindow extends StatelessWidget {
  const PanelAgentWindow({
    super.key,
    required this.serverId,
    required this.appId,
    this.onOpenTerminal,
  });

  final String serverId;

  /// `claude-code` or `codex`.
  final String appId;
  final ValueChanged<String>? onOpenTerminal;

  @override
  Widget build(BuildContext context) {
    return PanelSoftwareWindow(
      serverId: serverId,
      appId: appId,
      onOpenTerminal: onOpenTerminal,
    );
  }
}

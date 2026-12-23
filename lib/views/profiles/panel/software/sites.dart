import 'package:fl_clash/views/profiles/panel/software/window.dart';
import 'package:flutter/widgets.dart';

class PanelSitesWindow extends StatelessWidget {
  const PanelSitesWindow({
    super.key,
    required this.serverId,
    required this.server,
    this.onOpenTerminal,
  });

  final String serverId;

  /// `nginx` or `caddy`.
  final String server;
  final ValueChanged<String>? onOpenTerminal;

  @override
  Widget build(BuildContext context) {
    return PanelSoftwareWindow(
      serverId: serverId,
      appId: server,
      onOpenTerminal: onOpenTerminal,
    );
  }
}

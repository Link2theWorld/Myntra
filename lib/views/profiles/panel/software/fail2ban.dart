import 'package:fl_clash/views/profiles/panel/software/window.dart';
import 'package:flutter/widgets.dart';

class PanelFail2banWindow extends StatelessWidget {
  const PanelFail2banWindow({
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
      appId: 'fail2ban',
      onOpenTerminal: onOpenTerminal,
    );
  }
}

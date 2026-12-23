import 'package:flutter/widgets.dart';

/// Which ports the server lets in, and its network acceleration.
class PanelNetworkSection extends StatelessWidget {
  const PanelNetworkSection({super.key, required this.serverId});

  final String serverId;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

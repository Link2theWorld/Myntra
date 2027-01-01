import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether iOS holds traffic back while the tunnel is down.
class KillSwitchItem extends StatelessWidget {
  const KillSwitchItem({super.key});

  @override
  Widget build(BuildContext context) => ConfigToggleItem(
    title: (l) => l.systemLockdown,
    selector: vpnSettingProvider.select((vpn) => vpn.killSwitch),
    onChanged: (ref, on) => ref
        .read(vpnSettingProvider.notifier)
        .update((vpn) => vpn.copyWith(killSwitch: on)),
  );
}

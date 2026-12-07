import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/views/profiles/panel/common.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class PanelEngineLogsView extends ConsumerWidget {
  const PanelEngineLogsView({super.key, required this.serverId});

  final String serverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PanelBackdrop(
      child: Scaffold(
        backgroundColor: SkyColors.of(context).clear,
        title: context.appLocalizations.panelEngineLogs,
        body: const SizedBox(),
      ),
    );
  }
}

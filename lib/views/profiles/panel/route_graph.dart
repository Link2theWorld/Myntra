import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/panel/common.dart';
import 'package:fl_clash/views/profiles/panel/software/widgets.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

class PanelRouteGraphView extends StatelessWidget {
  const PanelRouteGraphView({super.key, required this.serverId});

  final String serverId;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    return PanelBackdrop(
      child: Scaffold(
        backgroundColor: SkyColors.of(context).clear,
        title: l.panelRouteGraph,
        body: PanelEmptyState(glyph: AppGlyphs.routeGraph, title: l.noInfo),
      ),
    );
  }
}

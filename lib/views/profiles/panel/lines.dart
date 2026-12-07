import 'dart:async';

import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Future<void> openPanelLineEditor(
  BuildContext context,
  PanelServer server, {
  PanelLine? line,
}) async {}

class PanelLineItem extends ConsumerWidget {
  const PanelLineItem({super.key, required this.server, required this.line});

  final PanelServer server;
  final PanelLine line;

  void _toggle(WidgetRef ref, bool enabled) {
    unawaited(
      globalState.safeRun(
        () => ref
            .read(panelActionsProvider.notifier)
            .setLineEnabled(server.id, line.id, enabled),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DecorationListItem(
      leading: GlyphIcon(ProtocolGlyphs.of(line.protocol)),
      title: Text(line.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text('${line.protocol} · ${line.port}'),
      trailing: Switch(
        value: line.enabled,
        semanticLabel: line.name,
        onChanged: (enabled) => _toggle(ref, enabled),
      ),
    );
  }
}

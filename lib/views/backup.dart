import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/panel_backup.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/backup_pairings.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class BackupView extends ConsumerStatefulWidget {
  const BackupView({super.key});

  @override
  ConsumerState<BackupView> createState() => _BackupViewState();
}

class _BackupViewState extends ConsumerState<BackupView> {
  /// Shows what [task] tells once it is done, and nothing when it was left.
  Future<void> _run(String title, Future<String?> Function() task) async {
    final message = await globalState.loadingRun<String?>(
      task,
      title: title,
      tag: LoadingTag.backup_restore,
    );
    if (message != null) {
      await dialogs.showAlert(
        title: title,
        message: TextSpan(text: message),
      );
    }
  }

  /// Null when the form was closed.
  Future<BackupPairingsChoice?> _choosePairings() async {
    const without = BackupPairingsChoice();
    if (ref.read(secretStoreProvider) == null) {
      return without;
    }
    final servers = await ref
        .read(panelServersProvider.notifier)
        .ensureLoaded();
    if (!mounted) {
      return null;
    }
    return servers.isEmpty
        ? without
        : showFormSheet<BackupPairingsChoice>(
            context: context,
            builder: (_) => const BackupPairingsForm(),
          );
  }

  Future<void> _backUp() async {
    final l = context.appLocalizations;
    final pairings = await _choosePairings();
    if (pairings == null || !mounted) {
      return;
    }
    await _run(l.backup, () async {
      final saved = await ref
          .read(backupActionProvider.notifier)
          .backup(
            (archive) async =>
                await picker.saveFileWithPath(getBackupFileName(), archive) !=
                null,
            pairingsPassword: pairings.password,
          );
      return saved ? l.backupSuccess : null;
    });
  }

  Future<List<PanelBackupEntry>?> _unlock(PanelPairingsOpener open) =>
      dialogs.showCommonDialog<List<PanelBackupEntry>>(
        dismissible: false,
        child: PanelPairingsUnlockDialog(open: open),
      );

  Future<void> _restore(RestoreOption option) async {
    final l = context.appLocalizations;
    final picked = await globalState.safeRun(
      picker.pickerFile,
      title: l.restore,
      silence: false,
    );
    if (picked == null || !mounted) {
      return;
    }
    await _run(l.restore, () async {
      final report = await ref.read(backupActionProvider.notifier).restore(
        option,
        (path) async {
          await File(path).writeAsBytes(await picked.readBytes());
          return path;
        },
        unlockPairings: _unlock,
      );
      return report == null ? null : restoreSummary(l, report);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final busy = ref.watch(loadingProvider(LoadingTag.backup_restore));
    final keepsServers = ref.watch(secretStoreProvider) != null;
    return Scaffold(
      isLoading: busy,
      title: l.backupAndRestore,
      body: ListView(
        padding: context.listInsets.page(
          top: context.contentTopPadding,
          bottom: 16 + context.bottomInset,
        ),
        children: [
          Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.listInsets.leading,
            ),
            child: Text(
              l.backupFileDesc,
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurfaceVariant),
            ),
          ),
          const SizedBox(height: 16),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Expanded(
                  child: _BigButton(
                    glyph: AppGlyphs.export,
                    label: l.backup,
                    onPressed: busy ? null : _backUp,
                  ),
                ),
                Expanded(
                  child: PopupAnchor(
                    targetBuilder: (open) => _BigButton(
                      glyph: AppGlyphs.importFile,
                      label: l.restoreFromFile,
                      onPressed: busy ? null : open,
                    ),
                    popupBuilder: (_) => PopupMenu(
                      items: [
                        for (final (option, label) in [
                          (RestoreOption.all, l.restoreAllData),
                          (RestoreOption.onlyProfiles, l.restoreOnlyConfig),
                          if (keepsServers)
                            (RestoreOption.onlyServers, l.restoreOnlyServers),
                        ])
                          PopupMenuItem(
                            label: label,
                            onPressed: () => _restore(option),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          generateSection(
            last: true,
            items: [
              ConfigOptionsItem<RestoreStrategy>(
                title: (l) => l.restoreStrategy,
                options: RestoreStrategy.values,
                textBuilder: (strategy) => strategy.label,
                selector: appSettingProvider.select(
                  (state) => state.restoreStrategy,
                ),
                onChanged: (ref, strategy) => ref
                    .read(appSettingProvider.notifier)
                    .update(
                      (state) => state.copyWith(restoreStrategy: strategy),
                    ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BigButton extends StatelessWidget {
  const _BigButton({
    required this.glyph,
    required this.label,
    required this.onPressed,
  });

  final Glyph glyph;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final foreground = context.colorScheme.onSurface.withValues(
      alpha: onPressed == null ? 0.38 : 1,
    );
    return Card(
      shape: AppShape.lg,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
      onPressed: onPressed,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        spacing: 10,
        children: [
          GlyphIcon(glyph, size: 32, color: foreground),
          Text(
            label,
            textAlign: TextAlign.center,
            style: AppTextStyle.headline
                .of(context)
                .copyWith(color: foreground),
          ),
        ],
      ),
    );
  }
}

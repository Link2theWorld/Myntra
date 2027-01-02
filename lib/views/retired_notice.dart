import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/legacy_rules.dart';
import 'package:fl_clash/common/retired_settings.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/site_rules.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/rules/site_rules_view.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _ofRules = {
  RetiredFeature.rulesMoved,
  RetiredFeature.rulesConfirm,
  RetiredFeature.rulesDropped,
};

Future<void> openSiteRules() => BaseNavigator.push<void>(
  rootNavigatorKey.currentContext!,
  const SiteRulesView(),
);

/// Tells whether a button said it was read: who quits before is told again.
Future<bool> tellOfRetired(WidgetRef ref, Set<RetiredFeature> features) async {
  final upgrade = ref.read(upgradeActionProvider.notifier);
  final counts = {
    ...carriedCounts(
      ref.read(siteRuleListProvider).rules,
      isMobile: !ref.read(coreHandlerProvider).isConcord,
    ),
    if (features.contains(RetiredFeature.servers))
      RetiredFeature.servers:
          (await ref.read(profilesActionProvider.notifier).unlistedServers())
              .length,
  };
  const counted = {..._ofRules, RetiredFeature.servers};
  final shown = [
    for (final feature in RetiredFeature.values)
      if (features.contains(feature))
        if (counts[feature] ?? 0 case final count
            when count > 0 || !counted.contains(feature))
          (feature, count),
  ];
  final looks = shown.isEmpty
      ? false
      : await dialogs.showCommonDialog<bool>(
          dismissible: false,
          child: RetiredNotice(shown),
        );
  if (looks == null) return false;
  await upgrade.confirm(features);
  if (looks) unawaited(openSiteRules());
  return true;
}

class RetiredNotice extends StatelessWidget {
  const RetiredNotice(this.features, {super.key});

  final List<(RetiredFeature, int)> features;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    return AlertDialog(
      title: l.retiredTitle,
      actions: [
        if (features.any((entry) => _ofRules.contains(entry.$1)))
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l.retiredSeeRules),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l.homeTipDone),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            for (final (feature, count) in features)
              _Line(
                glyph: _glyphOf(feature),
                text: _textOf(l, feature, count),
                action: feature == RetiredFeature.servers
                    ? const _KeepServers()
                    : null,
              ),
          ],
        ),
      ),
    );
  }
}

Glyph _glyphOf(RetiredFeature feature) => switch (feature) {
  RetiredFeature.certificate => AppGlyphs.certificate,
  RetiredFeature.onDemand => AppGlyphs.wifi,
  RetiredFeature.script => AppGlyphs.code,
  RetiredFeature.kernel => AppGlyphs.sliders,
  RetiredFeature.userAgent => AppGlyphs.account,
  RetiredFeature.webdav => AppGlyphs.cloudSync,
  RetiredFeature.custom => AppGlyphs.edit,
  RetiredFeature.servers => AppGlyphs.proxies,
  RetiredFeature.rulesMoved => AppGlyphs.rules,
  RetiredFeature.rulesConfirm => AppGlyphs.warning,
  RetiredFeature.rulesDropped => AppGlyphs.block,
  RetiredFeature.shortcuts => AppGlyphs.keyboard,
  RetiredFeature.appearance => AppGlyphs.paintbrush,
};

String _textOf(AppLocalizations l, RetiredFeature feature, int count) =>
    switch (feature) {
      RetiredFeature.certificate => l.retiredCertificate,
      RetiredFeature.onDemand => l.retiredOnDemand,
      RetiredFeature.script => l.retiredScript,
      RetiredFeature.kernel => l.retiredKernel,
      RetiredFeature.userAgent => l.retiredUserAgent,
      RetiredFeature.webdav => l.retiredWebdav,
      RetiredFeature.custom => l.retiredCustom,
      RetiredFeature.servers => l.retiredServers(count),
      RetiredFeature.rulesMoved => l.retiredRulesMoved(count),
      RetiredFeature.rulesConfirm => l.retiredRulesConfirm(count),
      RetiredFeature.rulesDropped => l.retiredRulesDropped(count),
      RetiredFeature.shortcuts => l.retiredShortcuts,
      RetiredFeature.appearance => l.retiredAppearance,
    };

class _Line extends StatelessWidget {
  const _Line({required this.glyph, required this.text, this.action});

  final Glyph glyph;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        GlyphIcon(glyph, size: 20, color: context.colorScheme.primary),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [Text(text), ?action],
          ),
        ),
      ],
    );
  }
}

class _KeepServers extends ConsumerStatefulWidget {
  const _KeepServers();

  @override
  ConsumerState<_KeepServers> createState() => _KeepServersState();
}

class _KeepServersState extends ConsumerState<_KeepServers> {
  var _isBusy = false;
  var _isKept = false;

  Future<void> _keep() async {
    final upgrade = ref.read(upgradeActionProvider.notifier);
    setState(() => _isBusy = true);
    Profile? saved;
    try {
      saved = await ref
          .read(profilesActionProvider.notifier)
          .saveUnlistedServers();
    } catch (error) {
      commonPrint.log(
        'keeping the servers failed: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
    if (saved == null) {
      dialogs.showBanner(
        currentAppLocalizations.cannotSave,
        level: BannerLevel.error,
      );
    } else {
      await upgrade.confirm({RetiredFeature.servers});
    }
    if (mounted) {
      setState(() {
        _isBusy = false;
        _isKept = saved != null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: _isKept
          ? Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                GlyphIcon(
                  AppGlyphs.checkCircle,
                  size: 16,
                  color: context.colorScheme.primary,
                ),
                Text(l.done),
              ],
            )
          : OutlinedButton(
              onPressed: _isBusy ? null : _keep,
              child: Text(l.retiredKeepServers),
            ),
    );
  }
}

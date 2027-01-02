import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/punycode.dart';
import 'package:fl_clash/common/site_address.dart';
import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/server_places.dart';
import 'package:fl_clash/providers/site_rules.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/home_servers.dart';
import 'package:fl_clash/views/node_region.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'target_sheet.dart';

enum _Tone { plain, good, warning, danger }

typedef _Note = ({String text, _Tone tone});

/// Whether somebody has to look at a rule for it to do what it says.
bool needsAttention(SiteRuleState? state) => switch (state?.status) {
  SiteRuleStatus.serverGone ||
  SiteRuleStatus.followsHome ||
  SiteRuleStatus.onlyDirect ||
  SiteRuleStatus.needsConfirm ||
  SiteRuleStatus.directRefused => true,
  _ => false,
};

Color? _colorOf(_Tone tone, ColorScheme colorScheme) => switch (tone) {
  _Tone.plain => null,
  _Tone.good => colorScheme.success,
  _Tone.warning => colorScheme.warning,
  _Tone.danger => colorScheme.error,
};

/// A site, where it goes, and whether it does.
class SiteRuleRow extends ConsumerWidget {
  const SiteRuleRow({super.key, required this.rule});

  final SiteRule rule;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.appLocalizations;
    final state = ref.watch(
      siteRuleStatesProvider.select((states) => states[rule.id]),
    );
    final places = ref.watch(serverPlacesProvider);
    final name = domainText(rule.site);
    final target = switch (rule.target?.name) {
      final name? => serverLabelOf(name, places),
      null => '',
    };
    final profileId = ref.watch(currentProfileIdProvider);
    final scope = ref.watch(
      profilesProvider.select(
        (profiles) => _scopeText(l, profiles, profileId, state),
      ),
    );
    final problem = _problemOf(l, state, target);
    final isUp = ref.watch(isRunUpProvider);
    final isPinned = state?.status == SiteRuleStatus.followsDefault;
    final isPending = state?.status == SiteRuleStatus.needsConfirm;
    final agreed = isPending ? rule.chosen(rule.to, target: rule.target) : rule;
    void confirm() => ref
        .read(siteRulesActionProvider.notifier)
        .change(
          (list) => list.confirm(rule.id),
          told: siteRuleSavedText(l, agreed, target),
        );
    void choose() => unawaited(showRuleTargets(context, rule: rule));

    return ContextMenuRegion(
      menuBuilder: (_) => [
        if (isPinned)
          PopupMenuItem(
            glyph: AppGlyphs.edit,
            label: l.siteRuleAdd,
            onPressed: choose,
          ),
        PopupMenuItem(
          glyph: AppGlyphs.delete,
          label: l.siteRuleRemove,
          danger: true,
          section: isPinned ? const PopupMenuSection() : null,
          onPressed: () => removeSiteRule(context, ref, rule.id, name),
        ),
      ],
      child: _HitBuilder(
        id: rule.id,
        hits: ref.watch(siteRuleHitsProvider),
        builder: (context, hit) {
          final strayed = problem == null && isUp
              ? _strayOf(l, hit?.leftBy, state, places, ref)
              : null;
          final note =
              problem ??
              (strayed == null
                  ? null
                  : (text: l.siteRuleWentBy(strayed), tone: _Tone.warning));
          final way = Text(
            [
              switch (rule.to) {
                SiteRoute.server => target,
                SiteRoute.home => l.siteRuleHome,
                SiteRoute.direct => l.siteRuleDirect,
                SiteRoute.block => l.siteRuleBlock,
              },
              if (rule.exact) siteWithWww(l, agreed, l.siteRuleOnlyThis),
            ].join(' · '),
          );
          final end = isPending
              ? TonalButton(label: l.confirm, onPressed: confirm)
              : note != null || state?.status == SiteRuleStatus.elsewhere
              ? null
              : _Standing(
                  text: !isUp
                      ? l.siteRuleWhenConnected
                      : hit == null
                      ? l.siteRuleUnused
                      : l.siteRuleUsed(hit.count),
                  isMet: isUp && hit != null,
                );
          return WidthBuilder(
            builder: (context, width) {
              final isRoomy = isRoomyRow(context, width);
              return DecorationListItem(
                leading: _RouteMark(rule: rule),
                title: Text(name),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isRoomy || isPending || end == null)
                      way
                    else
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 12,
                        children: [way, end],
                      ),
                    if (scope != null) Text(scope),
                    if (note != null)
                      Text(
                        note.text,
                        style: TextStyle(
                          color: _colorOf(note.tone, context.colorScheme),
                        ),
                      ),
                    if (!isRoomy && isPending)
                      Container(
                        alignment: AlignmentDirectional.centerStart,
                        padding: const EdgeInsets.only(top: 8),
                        child: end,
                      ),
                  ],
                ),
                trailing: !isRoomy || end == null
                    ? null
                    : ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: width / 3),
                        child: end,
                      ),
                onPressed: isPinned ? confirm : choose,
              );
            },
          );
        },
      ),
    );
  }

  String? _scopeText(
    AppLocalizations l,
    List<Profile> profiles,
    int? profileId,
    SiteRuleState? state,
  ) {
    String namesOf(Set<int> ids) => [
      for (final profile in profiles)
        if (ids.contains(profile.id)) profile.realLabel,
    ].join(' · ');
    final SiteScope(:only, :except) = rule.scope;
    if (only.isNotEmpty) return l.siteRuleOnlyInProfile(namesOf(only));
    final without = {
      ...except,
      if (state?.status == SiteRuleStatus.elsewhere) ?profileId,
    };
    return without.isEmpty ? null : l.siteRuleNotInProfile(namesOf(without));
  }

  _Note? _problemOf(AppLocalizations l, SiteRuleState? state, String target) =>
      switch (state?.status) {
        SiteRuleStatus.serverGone => (
          text: l.siteRuleServerGone(target),
          tone: _Tone.danger,
        ),
        SiteRuleStatus.followsHome => (
          text: l.siteRuleFollowsHome(target),
          tone: _Tone.warning,
        ),
        SiteRuleStatus.followsDefault => (
          text: l.siteRuleFollowsDefault(target),
          tone: _Tone.plain,
        ),
        SiteRuleStatus.onlyDirect => (
          text: l.siteRuleOnlyDirect(target),
          tone: _Tone.warning,
        ),
        SiteRuleStatus.needsConfirm => (
          text: rule.to == SiteRoute.direct
              ? l.siteRuleNeedsConfirm
              : l.siteRuleNeedsConfirmOther,
          tone: _Tone.warning,
        ),
        SiteRuleStatus.directRefused => (
          text: switch (directRefusalOf(rule.site, exact: rule.exact)) {
            DirectRefusal.sharedHost => l.siteRuleSharedHost,
            DirectRefusal.checksAddress => l.siteRuleDirectRefused,
            _ => l.siteRuleDirectUnavailable,
          },
          tone: _Tone.warning,
        ),
        _ => null,
      };

  /// Where the last connection left from, if that is a way out the rule does
  /// not name. What leaves through a group or Home may leave by any server.
  String? _strayOf(
    AppLocalizations l,
    String? leftBy,
    SiteRuleState? state,
    List<ServerPlace> places,
    WidgetRef ref,
  ) {
    if (leftBy == null || state?.status != SiteRuleStatus.active) return null;
    final isDirect = leftBy == _direct;
    final server = state?.server;
    final strayed = switch (rule.to) {
      SiteRoute.home => false,
      SiteRoute.direct => !isDirect,
      SiteRoute.block => true,
      SiteRoute.server =>
        leftBy != server &&
            server != null &&
            ref.read(groupsProvider).getGroup(server) == null,
    };
    return strayed &&
            (isDirect || places.any((place) => place.nodeNamed(leftBy) != null))
        ? isDirect
              ? l.siteRuleDirect
              : serverLabelOf(leftBy, places)
        : null;
  }
}

const _direct = 'DIRECT';

/// Rebuilds for the hits of one rule rather than for those of any.
class _HitBuilder extends StatefulWidget {
  const _HitBuilder({
    required this.id,
    required this.hits,
    required this.builder,
  });

  final int id;
  final SiteRuleHits hits;
  final Widget Function(BuildContext context, SiteRuleHit? hit) builder;

  @override
  State<_HitBuilder> createState() => _HitBuilderState();
}

class _HitBuilderState extends State<_HitBuilder> {
  late SiteRuleHit? _hit = widget.hits[widget.id];

  @override
  void initState() {
    super.initState();
    widget.hits.addListener(_onHit);
  }

  @override
  void didUpdateWidget(_HitBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hits != widget.hits) {
      oldWidget.hits.removeListener(_onHit);
      widget.hits.addListener(_onHit);
    }
    _hit = widget.hits[widget.id];
  }

  @override
  void dispose() {
    widget.hits.removeListener(_onHit);
    super.dispose();
  }

  void _onHit() {
    final hit = widget.hits[widget.id];
    if (hit != _hit) setState(() => _hit = hit);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _hit);
}

class _Standing extends StatelessWidget {
  const _Standing({required this.text, required this.isMet});

  static const _dot = 7.0;

  final String text;
  final bool isMet;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 6,
    children: [
      if (isMet)
        DecoratedBox(
          decoration: ShapeDecoration(
            color: _colorOf(_Tone.good, context.colorScheme),
            shape: AppShape.circle,
          ),
          child: const SizedBox.square(dimension: _dot),
        ),
      Flexible(
        child: Text(
          text,
          maxLines: 2,
          textAlign: TextAlign.end,
          overflow: TextOverflow.ellipsis,
          style: context.listCaptionStyle.toTabular,
        ),
      ),
    ],
  );
}

class _RouteMark extends ConsumerWidget {
  const _RouteMark({required this.rule});

  static const _size = 32.0;

  final SiteRule rule;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = rule.target?.name;
    final place = target == null
        ? null
        : ref.watch(
            serverPlacesProvider.select(
              (places) => places.firstWhereOrNull(
                (place) => place.nodeNamed(target) != null,
              ),
            ),
          );
    if (place != null) return PlaceFlag(place: place, size: _size);
    if (target == null ? null : countryInName(target) case final country?) {
      return FlagDisc(country: country, size: _size);
    }
    final colorScheme = context.colorScheme;
    return Container(
      width: _size,
      height: _size,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: colorScheme.onSurface.opacity10,
        shape: AppShape.circle,
      ),
      child: GlyphIcon(
        switch (rule.to) {
          SiteRoute.server => AppGlyphs.proxies,
          SiteRoute.home => AppGlyphs.home,
          SiteRoute.direct => AppGlyphs.direct,
          SiteRoute.block => AppGlyphs.block,
        },
        size: _size * 0.58,
        color: colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// A rule of an older version, shown as it was written and only to be deleted.
class OldRuleRow extends ConsumerWidget {
  const OldRuleRow({
    super.key,
    required this.id,
    required this.line,
    this.note,
  });

  OldRuleRow.frozen(FrozenRule rule, {Key? key})
    : this(
        key: key,
        id: rule.id,
        line: [
          rule.head,
          rule.target?.name ??
              (rule.to == SiteRoute.block
                  ? 'REJECT'
                  : currentAppLocalizations.siteRuleHome),
          if (rule.tail.isNotEmpty) rule.tail,
        ].join(','),
        note: (state) => switch (state?.status) {
          SiteRuleStatus.followsHome || SiteRuleStatus.serverGone =>
            currentAppLocalizations.siteRuleFrozenGone(rule.target?.name ?? ''),
          SiteRuleStatus.onlyDirect =>
            currentAppLocalizations.siteRuleOnlyDirect(rule.target?.name ?? ''),
          SiteRuleStatus.unsupported =>
            currentAppLocalizations.siteRulesDroppedDesc,
          _ => null,
        },
      );

  final int id;
  final String line;
  final String? Function(SiteRuleState? state)? note;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.appLocalizations;
    final problem = note?.call(
      ref.watch(siteRuleStatesProvider.select((states) => states[id])),
    );
    void delete() => ref
        .read(siteRulesActionProvider.notifier)
        .change(
          (list) => list.remove({id}),
          told: l.panelAccountLoginKeyRemoved(line),
        );
    return ContextMenuRegion(
      menuBuilder: (_) => [
        PopupMenuItem(
          glyph: AppGlyphs.delete,
          label: l.delete,
          danger: true,
          onPressed: delete,
        ),
      ],
      child: DecorationListItem(
        title: Text(line, style: AppTextStyle.subheadline.of(context)),
        subtitle: problem == null
            ? null
            : Text(
                problem,
                style: TextStyle(color: context.colorScheme.warning),
              ),
        trailing: IconButton(
          tooltip: l.delete,
          onPressed: delete,
          icon: const GlyphIcon(AppGlyphs.delete),
        ),
      ),
    );
  }
}

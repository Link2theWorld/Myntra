import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/punycode.dart';
import 'package:fl_clash/common/site_address.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:fl_clash/providers/node_exits.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/server_places.dart';
import 'package:fl_clash/providers/site_rules.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/home_route.dart';
import 'package:fl_clash/views/home_servers.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Null for what no rule can be made for, such as a machine at home.
PopupMenuItem? siteRuleMenuItem(BuildContext context, String host) {
  final address = parseSiteAddress(host);
  return address.isUsable
      ? PopupMenuItem(
          glyph: AppGlyphs.rules,
          label: context.appLocalizations.siteRuleAdd,
          onPressed: () {
            if (context.mounted) {
              unawaited(showRuleTargets(context, address: address));
            }
          },
        )
      : null;
}

Future<void> showRuleTargets(
  BuildContext context, {
  SiteAddress? address,
  SiteRule? rule,
}) => showFormSheet<void>(
  context: context,
  props: const SheetProps(detents: [0.78, 0.9]),
  builder: (context) => RuleTargets(
    address: address,
    rule: rule,
    onPicked: () => Navigator.of(context).pop(),
    builder: (context, site, sections) => Scaffold(
      title: domainText(site),
      body: Builder(
        builder: (context) => ListView(
          shrinkWrap: true,
          padding: context.listInsets.page(
            top: context.contentTopPadding,
            bottom: 20 + context.bottomInset,
          ),
          children: sections,
        ),
      ),
    ),
  ),
);

/// Every way the site at [address] can go, or that of [rule], each a tap away.
class RuleTargets extends ConsumerStatefulWidget {
  const RuleTargets({
    super.key,
    this.address,
    this.rule,
    required this.onPicked,
    required this.builder,
  }) : assert((address == null) != (rule == null));

  final SiteAddress? address;
  final SiteRule? rule;
  final VoidCallback onPicked;
  final Widget Function(
    BuildContext context,
    String site,
    List<Widget> sections,
  )
  builder;

  @override
  ConsumerState<RuleTargets> createState() => _RuleTargetsState();
}

class _RuleTargetsState extends ConsumerState<RuleTargets> {
  late String _host;

  /// What a rule names that takes the sites under it along.
  late String _wide;
  late bool _exact;
  late bool _isSettled;

  /// The rule for the one site that was asked for.
  int? _taken;

  String get _site => _exact ? _host : _wide;

  bool get _isAddress => isSiteAddress(_host);

  /// A direct rule shows a site the real address, so it takes no others along
  /// unless somebody asked for that.
  bool get _isDirectExact => _exact || !_isSettled;

  @override
  void initState() {
    super.initState();
    _readSite();
  }

  @override
  void didUpdateWidget(RuleTargets oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.address?.host != widget.address?.host) _readSite();
  }

  /// Takes up the rules that are there for the site, so that what is picked
  /// replaces the one that counts.
  void _readSite() {
    if (widget.rule case final rule?) {
      _host = _wide = rule.site;
      _exact = rule.exact;
      _isSettled = true;
      return;
    }
    final SiteAddress(:host, :main) = widget.address!;
    final rules = ref
        .read(siteRuleListProvider)
        .rules
        .inProfile(ref.read(currentProfileIdProvider));
    final taken =
        rules.lastWhereOrNull((rule) => rule.exact && rule.site == host) ??
        siteRulesByWww(rules)[host];
    _taken = taken?.id;
    _host = taken?.site ?? host;
    _wide =
        maxBy(
          rules
              .where((rule) => !rule.exact && isSiteUnder(host, rule.site))
              .map((rule) => rule.site)
              .where((site) => isSiteUnder(site, main)),
          (site) => site.length,
        ) ??
        main;
    _exact = _isSettled = taken != null;
  }

  SiteRule? _currentOf(SiteRules rules, int? profileId) {
    final changed = widget.rule;
    return changed != null
        ? rules.rules.firstWhereOrNull((rule) => rule.id == changed.id)
        : rules
              .inProfile(profileId)
              .lastWhereOrNull(
                (rule) =>
                    rule.site == _site && (rule.exact == _exact || _isAddress),
              );
  }

  void _pick(SiteRoute to, {ServerPlace? place}) {
    final exact =
        !_isAddress && (to == SiteRoute.direct ? _isDirectExact : _exact);
    final target = place == null
        ? null
        : SiteTarget(
            place.nodeLike(ref.read(selectedPlaceProvider)?.node).name,
            profile: ref.read(currentProfileIdProvider),
          );
    final made = SiteRule(
      id: widget.rule?.id ?? 0,
      site: exact ? _host : _wide,
      exact: exact,
      to: to,
      target: target,
    );
    ref
        .read(siteRulesActionProvider.notifier)
        .change(
          (list) => widget.rule == null
              ? list.add(
                  made.site,
                  to,
                  target: target,
                  exact: exact,
                  instead: exact ? null : _taken,
                )
              : list.choose(made.id, to, target: target, exact: exact),
          told: siteRuleSavedText(
            context.appLocalizations,
            made,
            place?.label ?? '',
          ),
        );
    widget.onPicked();
  }

  void _remove(SiteRule rule) {
    removeSiteRule(context, ref, rule.id, domainText(rule.site));
    widget.onPicked();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final places = ref.watch(serverPlacesProvider);
    final profileId = ref.watch(currentProfileIdProvider);
    final current = ref.watch(
      siteRuleListProvider.select(
        (state) => _currentOf(state.rules, profileId),
      ),
    );
    final refusal = directRefusalOf(
      _isDirectExact ? _host : _wide,
      exact: _isDirectExact,
    );
    Widget? checkOf(SiteRoute to) =>
        current?.to == to ? const SelectionCheck() : null;
    return widget.builder(context, _site, [
      if (!_isAddress)
        SegmentedControl(
          segments: [
            (false, l.siteRuleWithSubsites),
            (true, l.siteRuleOnlyThis),
          ],
          value: _exact,
          size: TonalButtonSize.bar,
          stretches: true,
          onChanged: (exact) => setState(() {
            _exact = exact;
            _isSettled = true;
          }),
        ),
      if (places.isEmpty)
        ListFooter(text: l.siteRuleNoServers)
      else
        generateSection(
          items: [
            _TargetRow(
              glyph: AppGlyphs.home,
              title: l.siteRuleHome,
              subtitle: l.siteRuleHomeDesc,
              trailing: checkOf(SiteRoute.home),
              onPressed: () => _pick(SiteRoute.home),
            ),
            DecorationListItem(
              separated: false,
              minVerticalPadding: 8,
              contentPadding: const EdgeInsets.symmetric(horizontal: 8),
              title: _PlaceGrid(
                places: places,
                picked: current?.to == SiteRoute.server
                    ? current?.target?.name
                    : null,
                onPressed: (place) => _pick(SiteRoute.server, place: place),
              ),
            ),
          ],
        ),
      generateSection(
        items: [
          if (refusal != DirectRefusal.address)
            _TargetRow(
              glyph: AppGlyphs.direct,
              title: l.siteRuleDirect,
              subtitle: switch (refusal) {
                null => [
                  if (_isDirectExact) _directText(l, _host),
                  system.isDesktop
                      ? l.siteRuleDirectBrowsers
                      : l.siteRuleDirectDesc,
                ].join('\n'),
                DirectRefusal.sharedHost => l.siteRuleSharedHost,
                _ => l.siteRuleDirectRefused,
              },
              trailing: checkOf(SiteRoute.direct),
              onPressed: refusal == null ? () => _pick(SiteRoute.direct) : null,
            ),
          _TargetRow(
            glyph: AppGlyphs.block,
            title: l.siteRuleBlock,
            subtitle: l.siteRuleBlockDesc,
            trailing: checkOf(SiteRoute.block),
            onPressed: () => _pick(SiteRoute.block),
          ),
        ],
      ),
      if (current != null)
        generateSection(
          items: [
            _TargetRow(
              glyph: AppGlyphs.delete,
              title: l.siteRuleRemove,
              color: colorScheme.error,
              onPressed: () => _remove(current),
            ),
          ],
        ),
    ]);
  }
}

String siteRuleSavedText(AppLocalizations l, SiteRule rule, String server) {
  final site = domainText(rule.site);
  return switch (rule.to) {
    SiteRoute.server => l.siteRuleSavedServer(site, server),
    SiteRoute.home => l.siteRuleSavedHome(site),
    SiteRoute.direct when rule.exact => _directText(l, rule.site),
    SiteRoute.direct => l.siteRuleSavedDirect(site),
    SiteRoute.block => l.siteRuleSavedBlock(site),
  };
}

/// For a rule that leaves the sites under [site] alone.
String _directText(AppLocalizations l, String site) => l.siteRuleDirectOnly(
  siteWithWww(
    l,
    SiteRule(id: 0, site: site, exact: true, to: SiteRoute.direct),
    domainText(site),
  ),
);

String siteWithWww(AppLocalizations l, SiteRule rule, String text) =>
    rule.www == null ? text : l.siteRuleWithWww(text);

void removeSiteRule(BuildContext context, WidgetRef ref, int id, String name) =>
    ref
        .read(siteRulesActionProvider.notifier)
        .change(
          (list) => list.remove({id}),
          told: context.appLocalizations.siteRuleRemoved(name),
        );

class _TargetRow extends StatelessWidget {
  const _TargetRow({
    required this.glyph,
    required this.title,
    this.subtitle,
    this.color,
    this.trailing,
    required this.onPressed,
  });

  final Glyph glyph;
  final String title;
  final String? subtitle;
  final Color? color;
  final Widget? trailing;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final isEnabled = onPressed != null;
    final faint = context.colorScheme.onSurface.opacity38;
    final ink = isEnabled ? color : faint;
    return Semantics(
      selected: trailing != null,
      enabled: isEnabled,
      child: DecorationListItem(
        leading: GlyphIcon(glyph, color: ink),
        title: Text(title, style: TextStyle(color: ink)),
        subtitle: switch (subtitle) {
          final subtitle? => Text(
            subtitle,
            style: TextStyle(color: isEnabled ? null : faint),
          ),
          null => null,
        },
        trailing: trailing,
        onPressed: onPressed,
      ),
    );
  }
}

class _PlaceGrid extends StatelessWidget {
  const _PlaceGrid({
    required this.places,
    required this.picked,
    required this.onPressed,
  });

  static const _tileWidth = 84.0;

  final List<ServerPlace> places;
  final String? picked;
  final ValueChanged<ServerPlace> onPressed;

  @override
  Widget build(BuildContext context) => WidthBuilder(
    builder: (context, width) {
      final columns = math.max(1, width ~/ _tileWidth);
      return Wrap(
        children: [
          for (final place in places)
            SizedBox(
              width: width / columns,
              child: _PlaceTile(
                place: place,
                isPicked: place.nodeNamed(picked) != null,
                onPressed: () => onPressed(place),
              ),
            ),
        ],
      );
    },
  );
}

class _PlaceTile extends StatelessWidget {
  const _PlaceTile({
    required this.place,
    required this.isPicked,
    required this.onPressed,
  });

  static const _flagSize = 44.0;

  final ServerPlace place;
  final bool isPicked;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    return Semantics(
      button: true,
      selected: isPicked,
      label: place.label,
      onTap: onPressed,
      excludeSemantics: true,
      child: PressSurface(
        fill: Colors.transparent,
        shape: AppShape.lg,
        look: PressLook.tint,
        selected: isPicked,
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
        onPressed: onPressed,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                PlaceFlag(place: place, size: _flagSize),
                if (isPicked)
                  const PositionedDirectional(
                    end: -4,
                    bottom: -4,
                    child: SelectionBadge(size: 20),
                  ),
              ],
            ),
            Text(
              place.label,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption1
                  .of(context, emphasized: isPicked)
                  .copyWith(
                    color: isPicked
                        ? colorScheme.onSurface
                        : colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

class PlaceFlag extends ConsumerWidget {
  const PlaceFlag({super.key, required this.place, required this.size});

  final ServerPlace place;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) => FlagDisc(
    country: ref.watch(
      nodeExitsProvider.select((exits) => placeCountry(place, exits)),
    ),
    size: size,
  );
}

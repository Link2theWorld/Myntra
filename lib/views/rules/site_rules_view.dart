import 'dart:async';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/punycode.dart';
import 'package:fl_clash/common/site_address.dart';
import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/site_rules.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/config/general.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'rule_row.dart';
import 'target_sheet.dart';

/// Which server, if any, single sites go by.
class SiteRulesView extends ConsumerStatefulWidget {
  const SiteRulesView({super.key});

  @override
  ConsumerState<SiteRulesView> createState() => _SiteRulesViewState();
}

class _SiteRulesViewState extends ConsumerState<SiteRulesView> {
  /// Long enough for the next letter of an address still being typed.
  static const _typingPause = Duration(milliseconds: 600);
  static const _mostRecent = 8;
  static const _fewRules = 12;
  static const _maxLength = 2048;

  final _controller = TextEditingController();
  final _focus = FocusNode();
  late final ScrollController _scroll;
  Timer? _pause;
  SiteAddress? _address;
  var _isPaused = false;
  var _recent = const <SiteAddress>[];

  @override
  void initState() {
    super.initState();
    _scroll = sheetScrollController(context);
    _recent = _readRecent();
    unawaited(ref.read(siteRuleListProvider.notifier).retrySaving());
    ref.listenManual(appVisibleProvider, (_, isVisible) {
      if (isVisible) setState(() => _recent = _readRecent());
    });
  }

  @override
  void dispose() {
    _pause?.cancel();
    _controller.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<SiteAddress> _readRecent() {
    final sites = <String, SiteAddress>{};
    for (final request in ref.read(requestsProvider).list.reversed) {
      final address = parseSiteAddress(request.metadata.host);
      if (address.kind == SiteKind.site) {
        sites.putIfAbsent(address.main, () => address);
      }
      if (sites.length == _mostRecent) break;
    }
    return sites.values.toList();
  }

  void _onTyped(String text) {
    _pause?.cancel();
    final isEmpty = text.trim().isEmpty;
    if (!isEmpty) _pause = Timer(_typingPause, _onPaused);
    setState(() {
      _isPaused = false;
      _address = isEmpty ? null : parseSiteAddress(text);
      if (isEmpty) _recent = _readRecent();
    });
  }

  void _onPaused() {
    _pause?.cancel();
    setState(() => _isPaused = _address != null);
  }

  void _fill(String text) {
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _onTyped(text);
  }

  void _onPicked() {
    _fill('');
    system.isDesktop ? _focus.requestFocus() : _focus.unfocus();
  }

  /// Once there are many rules, what is typed also looks for one of them.
  Set<int> _lookedFor(List<SiteRule> rules) {
    final typed = _controller.text.trim().toLowerCase();
    return {
      if (rules.length > _fewRules && typed.isNotEmpty)
        for (final rule in rules)
          if (rule.site.contains(typed) ||
              domainText(rule.site).contains(typed))
            rule.id,
    };
  }

  List<SiteRule> _sorted(
    List<SiteRule> rules,
    Map<int, SiteRuleState> states,
    Set<int> lookedFor,
  ) {
    int rankOf(SiteRule rule) => lookedFor.contains(rule.id)
        ? 0
        : needsAttention(states[rule.id])
        ? 1
        : 2;
    return rules.sorted((a, b) {
      final rank = rankOf(a) - rankOf(b);
      return rank != 0 ? rank : b.id - a.id;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final SiteRulesState(:rules, :damaged, :lostBlock, :notSaved) = ref.watch(
      siteRuleListProvider,
    );
    final lookedFor = _lookedFor(rules.rules);
    final sorted = _sorted(
      rules.rules,
      ref.watch(siteRuleStatesProvider),
      lookedFor,
    );
    final held = _heldScripts(rules);
    final isUsable = _address?.isUsable ?? false;
    final isBare =
        rules.rules.isEmpty &&
        rules.frozen.isEmpty &&
        rules.dropped.isEmpty &&
        held.isEmpty;
    final problems = [
      if (damaged) l.siteRulesBroken,
      if (lostBlock) l.siteRulesPartlyRead,
      if (notSaved) l.siteRulesNotSaved,
    ];
    return Scaffold(
      title: l.siteRules,
      body: Builder(
        builder: (context) => CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverPadding(
              padding: context.listInsets.page(
                top: context.contentTopPadding,
                bottom: 20 + context.bottomInset,
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final problem in problems) _Warning(problem),
                        _AddressField(
                          controller: _controller,
                          focus: _focus,
                          maxLength: _maxLength,
                          onChanged: _onTyped,
                          onSubmitted: _onPaused,
                          onCleared: () => _fill(''),
                        ),
                        if (_address case final address? when isUsable)
                          RuleTargets(
                            address: address,
                            onPicked: _onPicked,
                            builder: (_, site, sections) => Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _SiteName(domainText(site)),
                                ...sections,
                              ],
                            ),
                          )
                        else if (_address case final address?
                            when _isPaused && lookedFor.isEmpty)
                          _Refusal(address)
                        else if (_address == null && _recent.isNotEmpty)
                          _RecentSites(sites: _recent, onPicked: _fill),
                      ],
                    ),
                  ),
                  if (isBare && !isUsable)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: NullStatus(
                        illustration: NullStatusIllustration.rules,
                        label: l.siteRulesEmpty,
                        description: l.siteRulesEmptyDesc,
                      ),
                    ),
                  generateSliverSection(
                    items: sorted,
                    itemBuilder: (rule) =>
                        SiteRuleRow(key: ValueKey(rule.id), rule: rule),
                  ),
                  generateSliverSection(
                    title: l.siteRulesFrozen,
                    footer: l.siteRulesFrozenDesc,
                    items: rules.frozen,
                    itemBuilder: (rule) =>
                        OldRuleRow.frozen(rule, key: ValueKey(rule.id)),
                  ),
                  generateSliverSection<DroppedRule?>(
                    title: l.siteRulesDropped,
                    footer: l.siteRulesDroppedDesc,
                    items: [
                      ...rules.dropped,
                      if (rules.dropped.length > 1) null,
                    ],
                    itemBuilder: (rule) => rule == null
                        ? _RemoveAll(rules.dropped)
                        : OldRuleRow(
                            key: ValueKey(rule.id),
                            id: rule.id,
                            line: rule.line,
                          ),
                  ),
                  for (final profile in held)
                    SliverToBoxAdapter(child: _HeldScript(profile)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The tunnel keeps every connection to the servers by itself.
  List<Profile> _heldScripts(SiteRules rules) {
    final isGuarded =
        ref.watch(coreHandlerProvider).guardsTraffic &&
        ref.watch(authorizedTunEnableProvider) ==
            TunAuthorizationState.authorized;
    if (!system.isDesktop || isGuarded) return const [];
    return [
      for (final script in rules.scripts)
        if (!script.released) ?ref.watch(profileProvider(script.profile)),
    ];
  }
}

class _AddressField extends StatelessWidget {
  const _AddressField({
    required this.controller,
    required this.focus,
    required this.maxLength,
    required this.onChanged,
    required this.onSubmitted,
    required this.onCleared,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final int maxLength;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;
  final VoidCallback onCleared;

  @override
  Widget build(BuildContext context) => FilledInputTheme(
    child: TextField(
      controller: controller,
      focusNode: focus,
      autofocus: system.isDesktop,
      autocorrect: false,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.done,
      maxLines: 1,
      inputFormatters: [LengthLimitingTextInputFormatter(maxLength)],
      onChanged: onChanged,
      onSubmitted: (_) => onSubmitted(),
      decoration: InputDecoration(
        hintText: context.appLocalizations.siteRuleInputHint,
        suffixIcon: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => controller.text.isEmpty
              ? const SizedBox.shrink()
              : IconButton(
                  tooltip: UiLocalizations.of(context).clearSearch,
                  onPressed: onCleared,
                  icon: const GlyphIcon(AppGlyphs.clearField, fill: 1),
                ),
        ),
      ),
    ),
  );
}

class _SiteName extends StatelessWidget {
  const _SiteName(this.site);

  final String site;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 12),
    child: Semantics(
      header: true,
      liveRegion: true,
      child: Text(
        site,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.title3.of(context, emphasized: true),
      ),
    ),
  );
}

class _Refusal extends StatelessWidget {
  const _Refusal(this.address);

  final SiteAddress address;

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final text = Padding(
      padding: EdgeInsetsDirectional.only(
        start: context.listInsets.leading,
        top: 8,
      ),
      child: Text(
        switch (address.kind) {
          SiteKind.tooWide => l.siteRuleTooWide(domainText(address.host)),
          SiteKind.lan => l.siteRuleLan,
          _ => l.siteRuleInvalid,
        },
        style: AppTextStyle.footnote
            .of(context)
            .copyWith(color: context.colorScheme.error),
      ),
    );
    return Semantics(
      liveRegion: true,
      button: address.kind == SiteKind.lan,
      child: address.kind == SiteKind.lan
          ? GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => unawaited(
                BaseNavigator.push<void>(context, const GeneralView()),
              ),
              child: text,
            )
          : text,
    );
  }
}

class _RecentSites extends StatelessWidget {
  const _RecentSites({required this.sites, required this.onPicked});

  final List<SiteAddress> sites;
  final ValueChanged<String> onPicked;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ListHeader(title: context.appLocalizations.siteRuleRecent),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final site in sites)
            Chip(
              label: domainText(site.main),
              onPressed: () => onPicked(domainText(site.host)),
            ),
        ],
      ),
    ],
  );
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: ShapeDecoration(
        color: colorScheme.warningContainer,
        shape: AppShape.xl,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          GlyphIcon(
            AppGlyphs.warning,
            size: 20,
            color: colorScheme.onWarningContainer,
          ),
          Expanded(
            child: Text(
              text,
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: colorScheme.onWarningContainer),
            ),
          ),
        ],
      ),
    );
  }
}

class _RemoveAll extends ConsumerWidget {
  const _RemoveAll(this.rules);

  final List<DroppedRule> rules;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.appLocalizations;
    return DecorationListItem(
      title: Text(
        l.siteRulesRemoveAll,
        style: TextStyle(color: context.colorScheme.error),
      ),
      onPressed: () => ref
          .read(siteRulesActionProvider.notifier)
          .change(
            (list) => list.remove({for (final rule in rules) rule.id}),
            told: l.panelAccountLoginKeyRemoved(l.siteRulesDropped),
          ),
    );
  }
}

/// A profile whose rules a script used to change, to be let go by them again.
class _HeldScript extends ConsumerWidget {
  const _HeldScript(this.profile);

  final Profile profile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.appLocalizations;
    return generateSection(
      items: [
        DecorationListItem(
          title: Text(l.siteRulesScriptHeld(profile.realLabel)),
        ),
        DecorationListItem(
          title: Text(
            l.siteRulesScriptRelease,
            style: TextStyle(color: context.colorScheme.primary),
          ),
          onPressed: () =>
              ref.read(siteRulesActionProvider.notifier).release(profile.id),
        ),
      ],
    );
  }
}

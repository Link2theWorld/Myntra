import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/licenses/license_notices.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

typedef _Notices = ({
  List<LicenseNotice> fonts,
  List<LicenseNotice> components,
});

class LicensesView extends StatefulWidget {
  const LicensesView({super.key});

  @override
  State<LicensesView> createState() => _LicensesViewState();
}

class _LicensesViewState extends State<LicensesView> {
  // The registry's stream never closes when the app ships no notices.
  static const _loadLimit = Duration(seconds: 10);

  _Notices? _notices;
  var _query = SearchQuery('');

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final (fonts, components) = await (
      _orNone(loadFontNotices()),
      _orNone(loadComponentNotices()),
    ).wait;
    if (mounted) {
      setState(() => _notices = (fonts: fonts, components: components));
    }
  }

  Future<List<LicenseNotice>> _orNone(Future<List<LicenseNotice>> load) async {
    try {
      return await load.timeout(_loadLimit);
    } catch (error, stack) {
      commonPrint.log(
        'Licenses not read: $error\n$stack',
        logLevel: LogLevel.error,
      );
      return const [];
    }
  }

  List<LicenseNotice> _matching(List<LicenseNotice>? notices) => [
    ...?notices?.whereMatches(_query, (notice) => [notice.name]),
  ];

  Widget _buildSection(String title, List<LicenseNotice> notices) {
    return generateSliverSection(
      title: title,
      items: notices,
      addAutomaticKeepAlives: false,
      itemBuilder: (notice) => ListItem.open(
        key: ValueKey(notice.name),
        title: Text(notice.name),
        builder: (_) => LicenseTextView(notice),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final fonts = _matching(_notices?.fonts);
    final components = _matching(_notices?.components);
    return Scaffold(
      title: appLocalizations.thirdPartyLicenses,
      searchState: AppBarSearchState(
        onSearch: (query) => setState(() => _query = SearchQuery(query)),
      ),
      body: Builder(
        builder: (context) => NullStatusSwitcher(
          isLoading: _notices == null,
          isEmpty: fonts.isEmpty && components.isEmpty,
          isSearching: _query.isNotEmpty,
          nullStatus: NullStatus(
            illustration: NullStatusIllustration.data,
            label: appLocalizations.nullTip(
              appLocalizations.thirdPartyLicenses,
            ),
          ),
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: context.listInsets.page().copyWith(
                  top: context.sectionsTopPadding,
                  bottom: 16 + context.bottomInset,
                ),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    _buildSection(appLocalizations.licenseFonts, fonts),
                    _buildSection(
                      appLocalizations.licenseComponents,
                      components,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class LicenseTextView extends StatefulWidget {
  final LicenseNotice notice;

  const LicenseTextView(this.notice, {super.key});

  @override
  State<LicenseTextView> createState() => _LicenseTextViewState();
}

class _LicenseTextViewState extends State<LicenseTextView> {
  static const _maxTextWidth = 720.0;

  late final _blocks = widget.notice.readBlocks();

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return Scaffold(
      title: widget.notice.name,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.copy,
          tooltip: appLocalizations.copy,
          onPressed: () => dialogs.copy(widget.notice.fullText),
        ),
      ],
      body: SelectionArea(
        child: WidthBuilder(
          builder: (context, width) {
            final margin = math.max(
              context.listInsets.margin,
              (width - _maxTextWidth) / 2,
            );
            return ArrivalCacheExtentBuilder(
              builder: (cacheExtent) => PrismListView(
                scrollCacheExtent: cacheExtent,
                padding: EdgeInsets.symmetric(horizontal: margin).copyWith(
                  top: context.contentTopPadding,
                  bottom: 16 + context.bottomInset,
                ),
                itemCount: _blocks.length,
                itemBuilder: (_, index) => _LicenseBlockText(
                  _blocks[index],
                  isDivided: index > 0 && _blocks[index].isOpening,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _LicenseBlockText extends StatelessWidget {
  final LicenseBlock block;
  final bool isDivided;

  const _LicenseBlockText(this.block, {required this.isDivided});

  static const _gap = 12.0;
  static const _levelInset = 16.0;
  static const _dividerHeight = 40.0;

  @override
  Widget build(BuildContext context) {
    final text = Padding(
      padding: EdgeInsetsDirectional.only(
        start: block.level * _levelInset,
        bottom: _gap,
      ),
      child: Text(
        block.text,
        textAlign: block.isCentered ? TextAlign.center : TextAlign.start,
        style: AppTextStyle.subheadline
            .of(context)
            .copyWith(color: context.colorScheme.onSurfaceVariant, height: 1.5),
      ),
    );
    if (!isDivided) {
      return text;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: _dividerHeight),
        text,
      ],
    );
  }
}

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class AppearanceView extends StatelessWidget {
  const AppearanceView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      title: context.appLocalizations.appearance,
      body: Builder(
        builder: (context) => ListView(
          padding: context.listInsets.page(
            top: context.sectionsTopPadding,
            bottom: 16 + context.bottomInset,
          ),
          children: const [_ThemeModes(), _TextSize()],
        ),
      ),
    );
  }
}

class _ThemeModes extends ConsumerWidget {
  const _ThemeModes();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.appLocalizations;
    final current = ref.watch(
      themeSettingProvider.select((state) => state.themeMode),
    );
    return generateSection(
      title: l.themeMode,
      items: [
        for (final (mode, glyph, label) in [
          (ThemeMode.system, AppGlyphs.devices, l.followSystem),
          (ThemeMode.light, AppGlyphs.sun, l.light),
          (ThemeMode.dark, AppGlyphs.moon, l.dark),
        ])
          MergeSemantics(
            child: Semantics(
              inMutuallyExclusiveGroup: true,
              checked: mode == current,
              child: ListItem(
                leading: GlyphIcon(glyph),
                title: Text(label),
                trailing: mode == current ? const SelectionCheck() : null,
                onTap: () => ref
                    .read(themeSettingProvider.notifier)
                    .update((state) => state.copyWith(themeMode: mode)),
              ),
            ),
          ),
      ],
    );
  }
}

class _TextSize extends ConsumerStatefulWidget {
  const _TextSize();

  @override
  ConsumerState<_TextSize> createState() => _TextSizeState();
}

class _TextSizeState extends ConsumerState<_TextSize> {
  static const _stepsInOne = 20;
  static final _steps = ((maxTextScale - minTextScale) * _stepsInOne).round();

  /// Applied only once let go: the page moving under the thumb would drag the
  /// size on by itself.
  double? _dragged;

  void _save(TextScale Function(TextScale scale) change) {
    setState(() => _dragged = null);
    ref
        .read(themeSettingProvider.notifier)
        .update((state) => state.copyWith(textScale: change(state.textScale)));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    final saved = ref.watch(
      themeSettingProvider.select((state) => state.textScale),
    );
    final scale =
        _dragged ??
        (saved.enable
            ? saved.scale.clamp(minTextScale, maxTextScale)
            : MediaQuery.textScalerOf(context).scale(1));
    return generateSection(
      items: [
        ListItem.toggle(
          leading: const GlyphIcon(AppGlyphs.textSize),
          title: Text(l.textScale),
          value: saved.enable,
          onChanged: (value) => _save((scale) => scale.copyWith(enable: value)),
        ),
        DecorationListItem(
          minVerticalPadding: 12,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              Row(
                spacing: 12,
                children: [
                  const GlyphIcon(AppGlyphs.font, size: 16),
                  Expanded(
                    child: MergeSemantics(
                      child: Semantics(
                        label: l.textScale,
                        child: Slider(
                          min: minTextScale,
                          max: maxTextScale,
                          divisions: _steps,
                          value: scale,
                          label: '${(scale * 100).round()}%',
                          onChanged: saved.enable
                              ? (value) => setState(() => _dragged = value)
                              : null,
                          onChangeEnd: (value) => _save(
                            (scale) => scale.copyWith(
                              scale:
                                  (value * _stepsInOne).round() / _stepsInOne,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const GlyphIcon(AppGlyphs.font, size: 26),
                ],
              ),
              Text(
                l.textScalePreview,
                textAlign: TextAlign.center,
                textScaler: TextScaler.linear(scale),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

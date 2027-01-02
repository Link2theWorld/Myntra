import 'dart:convert';

import 'package:fl_clash/application.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/manager/window_manager.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:prism_ui/prism_ui.dart';

import '../helpers/default_fixtures.dart';

class _Core extends Mock implements CoreHandlerInterface {}

String _hex(Color color) =>
    color.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase();

Map<String, String> _colorsOf(ColorScheme scheme) => {
  for (final (name, color) in [
    ('primary', scheme.primary),
    ('onPrimary', scheme.onPrimary),
    ('primaryContainer', scheme.primaryContainer),
    ('onPrimaryContainer', scheme.onPrimaryContainer),
    ('primaryFixed', scheme.primaryFixed),
    ('primaryFixedDim', scheme.primaryFixedDim),
    ('onPrimaryFixed', scheme.onPrimaryFixed),
    ('onPrimaryFixedVariant', scheme.onPrimaryFixedVariant),
    ('secondary', scheme.secondary),
    ('onSecondary', scheme.onSecondary),
    ('secondaryContainer', scheme.secondaryContainer),
    ('onSecondaryContainer', scheme.onSecondaryContainer),
    ('secondaryFixed', scheme.secondaryFixed),
    ('secondaryFixedDim', scheme.secondaryFixedDim),
    ('onSecondaryFixed', scheme.onSecondaryFixed),
    ('onSecondaryFixedVariant', scheme.onSecondaryFixedVariant),
    ('tertiary', scheme.tertiary),
    ('onTertiary', scheme.onTertiary),
    ('tertiaryContainer', scheme.tertiaryContainer),
    ('onTertiaryContainer', scheme.onTertiaryContainer),
    ('tertiaryFixed', scheme.tertiaryFixed),
    ('tertiaryFixedDim', scheme.tertiaryFixedDim),
    ('onTertiaryFixed', scheme.onTertiaryFixed),
    ('onTertiaryFixedVariant', scheme.onTertiaryFixedVariant),
    ('error', scheme.error),
    ('onError', scheme.onError),
    ('errorContainer', scheme.errorContainer),
    ('onErrorContainer', scheme.onErrorContainer),
    ('surface', scheme.surface),
    ('onSurface', scheme.onSurface),
    ('surfaceDim', scheme.surfaceDim),
    ('surfaceBright', scheme.surfaceBright),
    ('surfaceContainerLowest', scheme.surfaceContainerLowest),
    ('surfaceContainerLow', scheme.surfaceContainerLow),
    ('surfaceContainer', scheme.surfaceContainer),
    ('surfaceContainerHigh', scheme.surfaceContainerHigh),
    ('surfaceContainerHighest', scheme.surfaceContainerHighest),
    ('onSurfaceVariant', scheme.onSurfaceVariant),
    ('outline', scheme.outline),
    ('outlineVariant', scheme.outlineVariant),
    ('shadow', scheme.shadow),
    ('scrim', scheme.scrim),
    ('inverseSurface', scheme.inverseSurface),
    ('onInverseSurface', scheme.onInverseSurface),
    ('inversePrimary', scheme.inversePrimary),
    ('surfaceTint', scheme.surfaceTint),
  ])
    name: _hex(color),
};

Map<String, Object?> _themeOf(ThemeData theme) => {
  'fontFamily': theme.fontFamily,
  'scaffoldBackground': _hex(theme.scaffoldBackgroundColor),
  'colors': _colorsOf(theme.colorScheme),
  'elevatedColors': switch (theme.elevatedColorScheme) {
    final scheme? => _colorsOf(scheme),
    null => null,
  },
};

void main() {
  testWidgets('a default install looks as recorded', (tester) async {
    late PrismApp app;
    final root = ApplicationState();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...buildConfigOverrides(Config.realFromJson(null)),
          coreHandlerProvider.overrideWithValue(CoreController.scoped(_Core())),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            final built = (root.build(context) as Consumer).builder(
              context,
              ref,
              const SizedBox.shrink(),
            );
            app =
                (built is HiddenWindowFocusGuard ? built.child : built)
                    as PrismApp;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final look = {
      'themeMode': app.themeMode.name,
      'liquidGlass': app.liquidGlass?.name,
      'textScale': app.textScale,
      'corners': {
        'xs': AppCorner.xs,
        'sm': AppCorner.sm,
        'md': AppCorner.md,
        'lg': AppCorner.lg,
        'xl': AppCorner.xl,
        'xxl': AppCorner.xxl,
        'listGroup': AppCorner.listGroup,
        'alert': AppCorner.alert,
        'full': AppCorner.full,
      },
      'light': _themeOf(app.theme!),
      'dark': _themeOf(app.darkTheme!),
    };
    expectDefault(
      'theme.json',
      '${const JsonEncoder.withIndent('  ').convert(look)}\n',
    );
  });
}

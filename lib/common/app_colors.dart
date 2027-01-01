import 'dart:ui';

import 'package:prism_ui/color.dart';
import 'package:prism_ui/color_scheme.dart';

import 'constant.dart';

final _schemes = <Brightness, ColorScheme>{};

/// Myntra's colors, which nothing changes but light and dark.
ColorScheme appColorScheme(Brightness brightness) =>
    _schemes[brightness] ??= seededColorScheme(
      seedColor: const Color(defaultPrimaryColor),
      brightness: brightness,
    );

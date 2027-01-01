import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

const _readingTracking = -0.02;

/// The server desktop's type, named for what a line of text does in a window.
extension PanelText on BuildContext {
  TextStyle get panelItem =>
      AppTextStyle.subheadline.of(this, emphasized: true);

  TextStyle get panelTileTitle => _quiet(AppTextStyle.footnote, strong: true);

  TextStyle get panelNote => _quiet(AppTextStyle.caption1).toTabular;

  TextStyle get panelUnit => _quiet(AppTextStyle.footnote, strong: true);

  TextStyle panelReading(AppTextStyle size) => size
      .of(this, emphasized: true)
      .toTabular
      .apply(letterSpacingDelta: size.size * _readingTracking);

  TextStyle _quiet(AppTextStyle style, {bool strong = false}) => style
      .of(this, emphasized: strong)
      .copyWith(color: colorScheme.onSurfaceVariant);
}

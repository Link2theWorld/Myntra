import 'package:fl_clash/common/string.dart';
import 'package:fl_clash/ui/fonts.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/typography.dart';

/// A country's flag cut to a disc, from the emoji font that comes with the app.
class RoundFlag extends StatelessWidget {
  const RoundFlag({super.key, required this.country, required this.size});

  /// Twemoji draws a flag 26 high in its 36 square.
  static const _flagHeight = 26 / 36;
  static const _bleed = 1.06;

  /// Keeps the whole sun of Taiwan's flag, which flies in its corner, inside
  /// the disc.
  static const _cornerSun = Alignment(-0.66, -0.42);

  final String country;
  final double size;

  @override
  Widget build(BuildContext context) {
    final emoji = size / _flagHeight * _bleed;
    final flag = country.countryFlagEmoji.nodeFlags;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: ClipOval(
          child: OverflowBox(
            alignment: flag == 'TW'.countryFlagEmoji
                ? _cornerSun
                : Alignment.center,
            maxWidth: double.infinity,
            maxHeight: double.infinity,
            child: Text(
              flag,
              textScaler: TextScaler.noScaling,
              style: AppTextStyle.custom(
                context,
                size: emoji,
                leading: emoji,
              ).copyWith(fontFamily: FontFamily.twEmoji.value),
            ),
          ),
        ),
      ),
    );
  }
}

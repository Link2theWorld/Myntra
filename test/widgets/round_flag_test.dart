import 'package:fl_clash/widgets/round_flag.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  Future<(String, AlignmentGeometry)> flown(
    WidgetTester tester,
    String country,
  ) async {
    await tester.pumpWidget(
      TestApp(
        child: Center(child: RoundFlag(country: country, size: 40)),
      ),
    );
    final disc = find.byType(RoundFlag);
    final text = tester.widget<Text>(
      find.descendant(of: disc, matching: find.byType(Text)),
    );
    final box = tester.widget<OverflowBox>(
      find.descendant(of: disc, matching: find.byType(OverflowBox)),
    );
    return (text.data!, box.alignment);
  }

  testWidgets('mainland China flies the flag of Taiwan, cut the same way', (
    tester,
  ) async {
    final taiwan = await flown(tester, 'TW');
    expect(taiwan.$1, '🇹🇼');
    expect(taiwan.$2, isNot(Alignment.center));
    expect(await flown(tester, 'CN'), taiwan);
  });

  testWidgets('any other flag is cut from its middle', (tester) async {
    expect(await flown(tester, 'JP'), ('🇯🇵', Alignment.center));
  });
}

import 'dart:async';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/features/licenses/license_notices.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/about.dart';
import 'package:fl_clash/views/licenses.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../helpers/glyph_finders.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

const _phone = Size(400, 800);
const _desktop = Size(1400, 1000);

Future<void> _pump(
  WidgetTester tester,
  Widget view, {
  Size size = _phone,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(
    overrides: [profilesProvider.overrideWith(TestProfiles.new)],
  );
  addTearDown(container.dispose);
  globalState.container = container;
  container.read(viewSizeProvider.notifier).update((_) => size);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(child: view),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    globalState.packageInfo = PackageInfo(
      appName: 'Myntra',
      packageName: 'com.example.myntra',
      version: '0.0.0',
      buildNumber: '1',
    );
  });

  setUp(() {
    LicenseRegistry.addLicense(
      () => Stream.fromIterable(const [
        LicenseEntryWithLineBreaks(['zlib'], 'Zlib terms.'),
        LicenseEntryWithLineBreaks(['angle', 'zlib'], 'BSD terms.'),
      ]),
    );
  });

  tearDown(LicenseRegistry.reset);

  for (final (name, size) in [('phone', _phone), ('desktop', _desktop)]) {
    testWidgets('about leads to the font licenses on a $name', (tester) async {
      await _pump(tester, const AboutView(), size: size);
      final l = currentAppLocalizations;

      await tester.scrollUntilVisible(
        find.text(l.thirdPartyLicenses),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(l.thirdPartyLicenses));
      await tester.pumpAndSettle();

      expect(find.byType(LicensesView), findsOne);
      expect(find.text(l.licenseFonts), findsOne);
      expect(find.textContaining('JetBrains Mono'), findsOne);
      expect(find.textContaining('Twemoji'), findsOne);
      expect(find.text(l.licenseComponents), findsOne);
      expect(find.text('angle'), findsOne);

      await tester.tap(find.textContaining('Twemoji'));
      await tester.pumpAndSettle();
      expect(find.byType(LicenseTextView), findsOne);
      expect(
        find.textContaining('creativecommons.org/licenses/by/4.0/'),
        findsOne,
      );
      expect(tester.takeException(), null);
    });
  }

  testWidgets('a component shows each of its licenses', (tester) async {
    await _pump(tester, const LicensesView());

    await tester.tap(find.text('zlib'));
    await tester.pumpAndSettle();

    expect(find.text('Zlib terms.'), findsOne);
    expect(find.text('BSD terms.'), findsOne);
    expect(
      find.descendant(
        of: find.byType(LicenseTextView),
        matching: find.byType(Divider),
      ),
      findsOne,
    );
  });

  testWidgets('search narrows both lists by name', (tester) async {
    await _pump(tester, const LicensesView());
    final l = currentAppLocalizations;

    await tester.tap(find.byGlyph(Glyphs.search));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText), 'ANG');
    await tester.pumpAndSettle();
    expect(find.text('angle'), findsOne);
    expect(find.text('zlib'), findsNothing);
    expect(find.text(l.licenseFonts), findsNothing);

    await tester.enterText(find.byType(EditableText), 'nothing like it');
    await tester.pumpAndSettle();
    expect(find.text(l.noSearchResults), findsOne);
  });

  testWidgets('the fonts show even when the components cannot be read', (
    tester,
  ) async {
    final unread = StreamController<LicenseEntry>();
    addTearDown(unread.close);
    LicenseRegistry.addLicense(() => unread.stream);
    await _pump(tester, const LicensesView());

    expect(find.textContaining('JetBrains Mono'), findsOne);
    expect(find.text(currentAppLocalizations.licenseComponents), findsNothing);
    expect(tester.takeException(), null);
  });

  testWidgets('a long license builds only what is in view and copies whole', (
    tester,
  ) async {
    final text = [
      for (var index = 0; index < 2000; index++) 'Clause $index applies.',
    ].join('\n\n');
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text']);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await _pump(
      tester,
      LicenseTextView(LicenseNotice(name: 'big', texts: [text])),
    );

    expect(find.text('Clause 0 applies.'), findsOne);
    expect(
      find.textContaining('applies.', skipOffstage: false).evaluate().length,
      lessThan(60),
    );

    await tester.tap(find.byGlyph(AppGlyphs.copy));
    await tester.pumpAndSettle();
    expect(copied, [text]);
  });
}

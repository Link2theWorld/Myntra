import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/panel_client.dart';
import 'package:fl_clash/views/profiles/panel/sign_in.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/fake_panel.dart';
import 'ops_harness.dart';

void main() {
  late FakePanels panels;

  setUp(() => panels = FakePanels()..loginKeys = FakeLoginKeys());

  Future<void> pumpSection(WidgetTester tester) => pumpOpsPage(
    tester,
    panels,
    ListView(children: const [PanelSignInSection(server: opsServer)]),
  );

  Future<void> choose(WidgetTester tester, String mode) async {
    await tester.tap(find.text(mode));
    await tester.pumpAndSettle();
  }

  testWidgets('a panel too old for login keys says Mintyx needs updating', (
    tester,
  ) async {
    final l = currentAppLocalizations;
    panels.nextChangeFailure = const PanelException(
      status: 404,
      code: 'not_found',
      message: 'no such endpoint',
    );
    await pumpSection(tester);

    await choose(tester, l.panelSignInKey);

    expect(find.text(l.panelFeatureOutdated), findsOneWidget);
    expect(find.text('no such endpoint'), findsNothing);
  });

  testWidgets('keys the panel keeps after a switch show as a warning', (
    tester,
  ) async {
    final l = currentAppLocalizations;
    await pumpSection(tester);
    await choose(tester, l.panelSignInKey);
    expect(find.text(l.panelSignInChanged), findsOneWidget);
    await tester.pump(BannerLevel.success.duration);
    await tester.pumpAndSettle();

    panels.changeFailures['deleteLoginKey'] = const PanelException(
      status: 500,
      code: 'internal',
    );
    await choose(tester, l.panelSignInPassword);

    expect(find.text(l.panelSignInOldKeysLeft), findsOneWidget);
    expect(panels.account.loginKeys, hasLength(1));
  });
}

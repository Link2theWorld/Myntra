import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/add_server.dart';
import 'package:fl_clash/views/profiles/add.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';
import '../helpers/host_scaffold.dart';
import 'package:prism_ui/prism_ui.dart';

ProviderContainer _containerFor(
  WidgetTester tester, {
  List<Profile> profiles = const [],
}) {
  const size = Size(1400, 1000);
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer(
    overrides: [profilesProvider.overrideWith(() => TestProfiles(profiles))],
  );
  addTearDown(container.dispose);
  globalState.container = container;
  container.read(viewSizeProvider.notifier).update((_) => size);
  return container;
}

Future<void> _openMenu(WidgetTester tester, ProviderContainer container) async {
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        child: HostScaffold(
          body: Center(
            child: AddProfileMenu(
              builder: (open) =>
                  FilledButton(onPressed: open, child: const Text('add')),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('add'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('offers the QR code, file and link entries', (tester) async {
    final container = _containerFor(tester);

    await _openMenu(tester, container);

    final l10n = currentAppLocalizations;
    expect(find.text(l10n.qrcode), findsOne);
    expect(find.text(l10n.file), findsOne);
    expect(find.text(l10n.link), findsOne);
    expect(find.text(l10n.customProfile), findsNothing);
    expect(tester.takeException(), null);
  });

  testWidgets('the link entry opens the add-server sheet', (tester) async {
    final container = _containerFor(tester);

    await _openMenu(tester, container);
    await tester.tap(find.text(currentAppLocalizations.link));
    await tester.pumpAndSettle();

    expect(find.byType(AddServerForm), findsOne);
    expect(tester.takeException(), null);
  });
}

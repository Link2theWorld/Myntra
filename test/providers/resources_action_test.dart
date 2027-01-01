import 'dart:async';

import 'package:drift/native.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

class _RecordingIconSetsAction extends IconSetsAction {
  final Map<String, int> requests = {};
  final Completer<void> started = Completer<void>();
  final Completer<void> release = Completer<void>();

  @override
  Future<IconSet> sync(IconSet iconSet) async {
    requests[iconSet.name] = (requests[iconSet.name] ?? 0) + 1;
    if (!started.isCompleted) {
      started.complete();
    }
    await release.future;
    return iconSet;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late db.Database testDatabase;
  late ProviderContainer container;
  late _RecordingIconSetsAction iconSetsAction;

  setUpAll(() => loadAppLocalizations(const Locale('en')));

  setUp(() async {
    testDatabase = db.Database(NativeDatabase.memory());
    db.database = testDatabase;
    await testDatabase.iconSetsDao.putAll([
      const IconSet(
        id: 1,
        name: 'Remote icons',
        url: 'https://example.com/icons.json',
      ).toCompanion(),
    ]);
    iconSetsAction = _RecordingIconSetsAction();
    container = ProviderContainer(
      overrides: [iconSetsActionProvider.overrideWith(() => iconSetsAction)],
    );
  });

  tearDown(() async {
    container.dispose();
    await testDatabase.close();
  });

  test('an auto update that overlaps one running leaves it the work', () async {
    final action = container.read(resourcesActionProvider.notifier);

    final first = action.autoUpdate();
    await iconSetsAction.started.future;
    await action.autoUpdate();
    iconSetsAction.release.complete();
    await first;

    expect(iconSetsAction.requests, {'Remote icons': 1});
  });
}

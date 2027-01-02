import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(mockPreferences);

  test('a burst of changes is saved once, as it stands at the end', () async {
    final container = ProviderContainer(
      overrides: buildConfigOverrides(
        const Config(themeProps: defaultThemeProps),
      ),
    );
    addTearDown(container.dispose);
    container.listen(configProvider, (_, _) {});
    final store = container.read(storeActionProvider.notifier);
    final ids = container.read(currentProfileIdProvider.notifier);

    for (final id in [1, 2, 3]) {
      ids.value = id;
      store.savePreferencesDebounce();
    }
    expect(await preferences.getConfigMap(), isNull);

    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect((await preferences.getConfigMap())?['currentProfileId'], 3);
  });
}

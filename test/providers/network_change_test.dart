import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/http.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/fake_concord.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a new network is told to the Core and opens nothing', () async {
    final concord = await FakeConcord.open(guarded: true);
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(
          CoreController.scoped(concord.service),
        ),
        strictModeSupportedProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(coreStatusProvider.notifier).value = CoreStatus.connected;
    final core = container.read(coreActionProvider.notifier);
    NoRoute? route() => FlClashHttpOverrides.noRouteFor(container.read);

    await concord.start();
    for (final (running, guard, strict, refusal) in [
      (true, GuardState.blocked, false, NoRoute.guarded),
      (true, GuardState.exposed, false, NoRoute.guarded),
      (false, GuardState.blocked, false, NoRoute.guarded),
      (false, GuardState.blocked, true, NoRoute.strict),
    ]) {
      container.read(runTimeProvider.notifier).value = running ? 1 : null;
      container.read(coreGuardStateProvider.notifier).value = guard;
      container.read(strictModeProvider.notifier).value = strict;
      concord.calls.clear();
      concord.helper!.requests.clear();
      expect(route(), refusal);

      await core.reportNetworkChange();

      expect(concord.calls, ['network.update']);
      expect(concord.helper!.requests, isEmpty);
      expect(route(), refusal);
      expect(container.read(coreGuardStateProvider), guard);
    }
  });
}

import 'package:fl_clash/bootstrap.dart';
import 'package:fl_clash/common/system_identity.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/fingerprint.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod/riverpod.dart';

import 'helpers/fake_concord.dart';
import 'helpers/fake_identity.dart';
import 'helpers/preferences.dart';

late List<String> _calls;

class _SystemAction extends SystemAction {
  @override
  Future<void> updateTray() async {}
}

class _CommonAction extends CommonAction {
  @override
  Future<void> settleUpdateDownloads() async {}

  @override
  void startAutoUpdate() {}
}

class _CoreAction extends CoreAction {
  @override
  Future<void> startCore() async => _calls.add('core');
}

class _SetupAction extends SetupAction {
  @override
  Future<void> initStatus() async => _calls.add('run');
}

class _ProfilesAction extends ProfilesAction {
  @override
  Future<void> autoUpdateProfiles() async => _calls.add('subscriptions');
}

class _ResourcesAction extends ResourcesAction {
  @override
  Future<void> autoUpdate() async => _calls.add('rule sets');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final desktop in [true, false]) {
    test('a start on ${desktop ? 'Concord' : 'the phone'} updates the rule '
        'sets once the run is set up', () async {
      _calls = [];
      await mockPreferences();
      final container = ProviderContainer(
        overrides: [
          if (desktop)
            coreHandlerProvider.overrideWithValue(
              CoreController.scoped((await FakeConcord.open()).service),
            ),
          systemActionProvider.overrideWith(_SystemAction.new),
          commonActionProvider.overrideWith(_CommonAction.new),
          coreActionProvider.overrideWith(_CoreAction.new),
          setupActionProvider.overrideWith(_SetupAction.new),
          profilesActionProvider.overrideWith(_ProfilesAction.new),
          resourcesActionProvider.overrideWith(_ResourcesAction.new),
          systemIdentityHostProvider.overrideWithValue(
            FakeIdentityHost(const SystemIdentity()),
          ),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      globalState.isAttach = false;
      addTearDown(() => globalState.isAttach = false);
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(acceptedDisclaimerVersion: 1));

      await bootstrap.attach();

      expect(_calls, ['subscriptions', 'core', 'run', 'rule sets']);
      expect(container.read(initProvider), isTrue);
    });
  }
}

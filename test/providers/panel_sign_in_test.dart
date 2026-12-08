import 'dart:convert';

import 'package:fl_clash/common/panel.dart';
import 'package:fl_clash/common/panel_client.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:fl_clash/providers/panel_sign_in.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/fake_panel.dart';
import '../helpers/preferences.dart';

const _tokyo = PanelServer(
  id: 'tokyo',
  name: 'Tokyo',
  url: 'https://tokyo.example.com/mintyx',
  fingerprint: fakePanelCertificate,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSecretStore store;
  late FakePanels panels;
  late FakeLoginKeys keys;
  late ProviderContainer container;

  setUp(() async {
    await mockPreferences({
      'panel_servers': json.encode([_tokyo]),
    });
    store = FakeSecretStore()..secrets[_tokyo.id] = fakePanelToken;
    keys = FakeLoginKeys();
    panels = FakePanels()..loginKeys = keys;
    container = ProviderContainer(overrides: panels.overrides(store));
    addTearDown(container.dispose);
    await container.read(panelServersProvider.notifier).ensureLoaded();
  });

  PanelSecrets secrets() => PanelSecrets.decode(store.secrets[_tokyo.id])!;

  Future<void> setMode(PanelSignInMode mode) =>
      container.read(panelSignInActionsProvider.notifier).setMode(_tokyo, mode);

  Map<int, String> scopes() => {
    for (final key in panels.account.loginKeys) key.id: key.scope,
  };

  test(
    'the pairing token turns into an everyday key and a hardware key',
    () async {
      await setMode(PanelSignInMode.hardware);

      final held = secrets();
      expect(held.token, isEmpty);
      expect(held.signInMode, PanelSignInMode.hardware);
      expect(held.loginKey?.privateKey, 'software-private-1');
      expect(held.hardwareKey?.privateKey, 'hardware-private-2');
      expect(scopes(), {
        held.loginKey!.id: PanelTokenScope.read,
        held.hardwareKey!.id: PanelTokenScope.write,
      });
      expect(panels.account.revokedTokens, {fakePanelToken});
      expect(
        (await container.read(panelSignInProvider(_tokyo.id).future)).mode,
        PanelSignInMode.hardware,
      );
    },
  );

  test('turning Touch ID on and off moves the right to change', () async {
    await setMode(PanelSignInMode.key);
    final everyday = secrets().loginKey!.id;
    expect(scopes(), {everyday: PanelTokenScope.write});

    await setMode(PanelSignInMode.hardware);
    final hardware = secrets().hardwareKey!.id;
    expect(scopes(), {
      everyday: PanelTokenScope.read,
      hardware: PanelTokenScope.write,
    });

    final prompts = panels.account.touchIdPrompts;
    await setMode(PanelSignInMode.key);
    expect(panels.account.touchIdPrompts, greaterThan(prompts));
    expect(secrets().signInMode, PanelSignInMode.key);
    expect(scopes(), {everyday: PanelTokenScope.write});
  });

  test('back to the password gets a new token and drops the keys', () async {
    await setMode(PanelSignInMode.hardware);
    await setMode(PanelSignInMode.password);

    final held = secrets();
    expect(held.signInMode, PanelSignInMode.password);
    expect(held.token, startsWith('mtx_FakeNewToken'));
    expect(panels.account.tokens.map((token) => token.name), ['Myntra']);
    expect(panels.account.loginKeys, isEmpty);
  });

  test('a panel too old for login keys leaves the token in place', () async {
    panels.nextChangeFailure = const PanelException(
      status: 404,
      code: 'not_found',
      message: 'no such endpoint',
    );
    await expectLater(
      setMode(PanelSignInMode.key),
      throwsA(
        isA<PanelException>().having((e) => e.isOutdated, 'outdated', isTrue),
      ),
    );
    expect(store.secrets[_tokyo.id], fakePanelToken);
    expect(panels.account.loginKeys, isEmpty);
  });
}

import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/panel.dart';
import 'package:fl_clash/common/panel_client.dart';
import 'package:fl_clash/common/secret_store.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_panel.dart';
import '../helpers/preferences.dart';

const _token = fakePanelToken;
const _otherToken = 'mtx_U2Vjb25kVG9rZW5Gb3JUaGVTYW1lUGFuZWxfX18';
const _presented = fakePanelCertificate;

PanelPairing _pairing({String token = _token, String fingerprint = ''}) =>
    PanelPairing(
      url: 'https://panel.example.com/mintyx',
      token: token,
      name: 'Tokyo',
      fingerprint: fingerprint,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSecretStore store;
  late FakePanels panels;

  ProviderContainer buildContainer() {
    final container = ProviderContainer(overrides: panels.overrides(store));
    addTearDown(container.dispose);
    return container;
  }

  setUp(() async {
    store = FakeSecretStore();
    panels = FakePanels();
    await mockPreferences();
  });

  Future<String> savedPreferences() async {
    final raw = await SharedPreferences.getInstance();
    return [for (final key in raw.getKeys()) '$key=${raw.get(key)}'].join('\n');
  }

  test('a pinned panel is saved without its token, which goes to the '
      'credential store', () async {
    final container = buildContainer();
    container.read(panelServersProvider);
    await pumpEventQueue();

    final server = await container
        .read(panelActionsProvider.notifier)
        .pair(
          _pairing(fingerprint: _presented),
          trustCertificate: (_) => fail('a pinned panel asks nothing'),
        );
    await pumpEventQueue();

    expect(server, isNotNull);
    expect(server!.fingerprint, _presented);
    expect(store.secrets, {server.id: _token});
    expect(container.read(panelServersProvider), [server]);
    expect(await preferences.getPanelServers(), [server]);
    final saved = await savedPreferences();
    expect(saved, contains('panel.example.com'));
    expect(saved, isNot(contains('mtx_')));
    expect(panels.apis.single.closed, isTrue);
  });

  test('an untrusted certificate is pinned once the user trusts it', () async {
    final container = buildContainer();
    final asked = <String>[];

    final server = await container
        .read(panelActionsProvider.notifier)
        .pair(
          _pairing(),
          trustCertificate: (fingerprint) async {
            asked.add(fingerprint);
            return true;
          },
        );

    expect(asked, [_presented]);
    expect(server?.fingerprint, _presented);
    expect(store.secrets.values, [_token]);
  });

  test('declining the certificate stores nothing', () async {
    final container = buildContainer();

    final server = await container
        .read(panelActionsProvider.notifier)
        .pair(_pairing(), trustCertificate: (_) async => false);

    expect(server, isNull);
    expect(store.secrets, isEmpty);
    expect(container.read(panelServersProvider), isEmpty);
  });

  test('a certificate other than the pinned one is refused without '
      'asking', () async {
    final container = buildContainer();

    await expectLater(
      container
          .read(panelActionsProvider.notifier)
          .pair(
            _pairing(fingerprint: 'a' * 64),
            trustCertificate: (_) => fail('a pin is never overridden'),
          ),
      throwsA(
        isA<PanelCertificateException>().having(
          (e) => e.changed,
          'changed',
          true,
        ),
      ),
    );
    expect(store.secrets, isEmpty);
    expect(container.read(panelServersProvider), isEmpty);
  });

  test('a token the panel refuses is not stored', () async {
    panels.failures['Tokyo'] = const PanelException(
      status: 401,
      code: 'unauthorized',
    );
    final container = buildContainer();

    await expectLater(
      container
          .read(panelActionsProvider.notifier)
          .pair(
            _pairing(fingerprint: _presented),
            trustCertificate: (_) async => true,
          ),
      throwsA(isA<PanelException>()),
    );
    expect(store.secrets, isEmpty);
    expect(container.read(panelServersProvider), isEmpty);
  });

  test('pairing the same address again replaces its token in place', () async {
    final container = buildContainer();
    final actions = container.read(panelActionsProvider.notifier);
    final first = await actions.pair(
      _pairing(fingerprint: _presented),
      trustCertificate: (_) async => true,
    );
    final second = await actions.pair(
      _pairing(token: _otherToken, fingerprint: _presented),
      trustCertificate: (_) async => true,
    );

    expect(second!.id, first!.id);
    expect(store.secrets, {first.id: _otherToken});
    expect(container.read(panelServersProvider), hasLength(1));
  });

  test('a pairing the panel list cannot save leaves the credential store as '
      'it was', () async {
    final saving = await mockRefusingPreferences();
    final container = buildContainer();
    final actions = container.read(panelActionsProvider.notifier);
    final first = await actions.pair(
      _pairing(fingerprint: _presented),
      trustCertificate: (_) async => true,
    );
    saving.refuse = true;

    await expectLater(
      actions.pair(
        _pairing(token: _otherToken, fingerprint: _presented),
        trustCertificate: (_) async => true,
      ),
      throwsA(isA<PanelListSaveException>()),
    );
    await expectLater(
      actions.pair(
        const PanelPairing(
          url: 'https://osaka.example.com',
          token: _otherToken,
          name: 'Osaka',
          fingerprint: _presented,
        ),
        trustCertificate: (_) async => true,
      ),
      throwsA(isA<PanelListSaveException>()),
    );

    expect(store.secrets, {first!.id: _token});
    expect(container.read(panelServersProvider), [first]);
  });

  test('removing a panel deletes its token too', () async {
    final container = buildContainer();
    container.read(panelServersProvider);
    await pumpEventQueue();
    final actions = container.read(panelActionsProvider.notifier);
    final server = await actions.pair(
      _pairing(fingerprint: _presented),
      trustCertificate: (_) async => true,
    );

    await actions.remove(server!);
    await pumpEventQueue();

    expect(store.secrets, isEmpty);
    expect(container.read(panelServersProvider), isEmpty);
    expect(await preferences.getPanelServers(), isEmpty);
  });

  test('the overview reads the token from the credential store', () async {
    final container = buildContainer();
    final server = await container
        .read(panelActionsProvider.notifier)
        .pair(
          _pairing(fingerprint: _presented),
          trustCertificate: (_) async => true,
        );

    final overview = await container.read(
      panelOverviewProvider(server!.id).future,
    );

    expect(overview.status.lineCount, 2);
    expect(overview.engine.running, isTrue);
    expect(panels.apis.last.token, _token);
  });

  test('a server whose token is gone reports it', () async {
    final container = buildContainer();
    final server = await container
        .read(panelActionsProvider.notifier)
        .pair(
          _pairing(fingerprint: _presented),
          trustCertificate: (_) async => true,
        );
    store.secrets.clear();
    container.invalidate(panelApiProvider(server!.id));

    await expectLater(
      container.read(panelOverviewProvider(server.id).future),
      throwsA(isA<PanelTokenMissingException>()),
    );
  });

  group('the token stays out of', () {
    test('the app log', () {
      final printed = <String>[];
      final original = debugPrint;
      debugPrint = (message, {wrapWidth}) => printed.add(message ?? '');
      addTearDown(() => debugPrint = original);

      commonPrint.log('request Authorization: Bearer $_token');
      commonPrint.log(
        'pair myntra://panel?url=https%3A%2F%2Fa.b&token=$_token',
      );

      expect(printed, hasLength(2));
      expect(printed.join('\n'), isNot(contains(_token.substring(4))));
    });

    test('the diagnostics export', () {
      final bytes = diagnosticsArchive((
        summary: 'Myntra panel token $_token',
        logs: '[APP] Bearer $_token\n[APP] myntra://panel?token=$_token',
        home: null,
      ));
      final archive = ZipDecoder().decodeBytes(bytes);
      for (final name in [diagnosticsSummaryName, diagnosticsLogsName]) {
        final text = utf8.decode(archive.findFile(name)!.content);
        expect(text, isNot(contains(_token.substring(4))), reason: name);
      }
    });

    test('the error banners', () {
      final appLocalizations = currentAppLocalizations;
      const errors = <Object>[
        PanelException(status: 401, code: 'unauthorized'),
        PanelException(status: 403, code: 'forbidden'),
        PanelException(status: 502, code: 'engine', message: 'xray exited'),
        PanelException(status: 404, code: 'not_found'),
        PanelException.notPanel(),
        PanelCertificateException(presented: _presented, pinned: 'ab'),
        PanelCertificateException(presented: _presented),
        PanelTokenMissingException(),
        PanelListSaveException(),
        PanelLineException(PanelLineIssue.outdated),
        PanelLineException(PanelLineIssue.missing),
        PanelLineException(PanelLineIssue.refused, 'Caddy is not installed'),
        PanelLineException(PanelLineIssue.notApplied, 'xray exited'),
        SecretStoreException('CredWrite', 0),
      ];
      for (final error in errors) {
        final message = userFacingErrorMessage(error, appLocalizations);
        expect(message, isNotEmpty);
        expect(message, isNot(contains('mtx_')), reason: '$error');
      }
    });
  });
}

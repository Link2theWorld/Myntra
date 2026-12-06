import 'package:fl_clash/common/panel_client.dart';
import 'package:fl_clash/common/secret_store.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

const fakePanelToken = 'mtx_Q2hhbmdlTWVJbkNsZWFyVGV4dE5ldmVyX0V2ZXI';
const fakePanelCertificate =
    '953b97fe2f80a558c7ef912af0fd44f1d9f87c43185b6c5f5ac11b9ebb180051';

class FakeSecretStore implements SecretStore {
  final secrets = <String, String>{};

  @override
  Future<String?> read(String account) async => secrets[account];

  @override
  Future<void> write(String account, String secret) async {
    secrets[account] = secret;
  }

  @override
  Future<void> delete(String account) async {
    secrets.remove(account);
  }
}

/// Panels behind [fakePanelCertificate], which a client must pin to reach.
class FakePanels {
  final failures = <String, Exception>{};
  final calls = <String>[];
  final apis = <FakePanelApi>[];
  var status = const PanelStatus(
    lineCount: 2,
    clientCount: 5,
    activeClientCount: 4,
    totalUp: 1024,
    totalDown: 0,
  );
  var engine = const PanelEngine(running: true, version: '25.10.15');
  var lines = const <PanelLine>[];
  var visitors = const <PanelVisitor>[];

  PanelApi create(PanelServer server, String token) {
    final api = FakePanelApi._(this, server, token);
    apis.add(api);
    return api;
  }

  List<Override> overrides(SecretStore store) => [
    secretStoreProvider.overrideWithValue(store),
    panelApiFactoryProvider.overrideWithValue(create),
  ];
}

class FakePanelApi extends Fake implements PanelApi {
  FakePanelApi._(this._panels, this.server, this.token);

  final FakePanels _panels;
  final PanelServer server;
  final String token;
  var closed = false;

  @override
  String get url => server.url;

  Future<T> _answer<T>(String call, T Function() value) async {
    if (_panels.failures[server.name] case final failure?) throw failure;
    if (server.fingerprint.isEmpty) {
      throw const PanelCertificateException(presented: fakePanelCertificate);
    }
    if (server.fingerprint != fakePanelCertificate) {
      throw PanelCertificateException(
        presented: fakePanelCertificate,
        pinned: server.fingerprint,
      );
    }
    _panels.calls.add(call);
    return value();
  }

  @override
  Future<PanelStatus> status() => _answer('status', () => _panels.status);

  @override
  Future<PanelEngine> engine() => _answer('engine', () => _panels.engine);

  @override
  Future<void> restartEngine() => _answer('restart', () {});

  @override
  Future<List<PanelLine>> lines() => _answer('lines', () => _panels.lines);

  @override
  Future<void> setLineEnabled(int id, bool enabled) =>
      _answer('line $id $enabled', () {});

  @override
  Future<List<PanelVisitor>> visitors() =>
      _answer('visitors', () => _panels.visitors);

  @override
  Future<void> setVisitorEnabled(int id, bool enabled) =>
      _answer('visitor $id $enabled', () {});

  @override
  Future<String> subscriptionUrl(int visitorId) => _answer(
    'share $visitorId',
    () => '${server.url}/sub/t$visitorId?format=myntra',
  );

  @override
  void close() => closed = true;
}

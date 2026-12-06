import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:fl_clash/common/panel.dart';
import 'package:fl_clash/common/panel_client.dart';
import 'package:fl_clash/common/secret_store.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/panel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart' show Override;

const fakePanelToken = 'mtx_Q2hhbmdlTWVJbkNsZWFyVGV4dE5ldmVyX0V2ZXI';
const fakePanelCertificate =
    '953b97fe2f80a558c7ef912af0fd44f1d9f87c43185b6c5f5ac11b9ebb180051';

Uint8List _hex(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

// RFC 8032 section 7.1 public test vectors (vectors 1 and 2).
({String privateKeyPem, String publicKeyAuthorized, OpenSSHEd25519KeyPair pair})
fakeEd25519Key({bool second = false}) {
  final seed = _hex(
    second
        ? '4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb'
        : '9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60',
  );
  final pub = _hex(
    second
        ? '3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c'
        : 'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a',
  );
  final pair = OpenSSHEd25519KeyPair(
    pub,
    Uint8List.fromList([...seed, ...pub]),
    'test',
  );
  final blob = pair.toPublicKey().encode();
  return (
    privateKeyPem: pair.toPem(),
    publicKeyAuthorized: 'ssh-ed25519 ${base64.encode(blob)}',
    pair: pair,
  );
}

final _clientKey = fakeEd25519Key();
final _hostKey = fakeEd25519Key(second: true);
final fakeSshPrivateKey = _clientKey.privateKeyPem;
final fakeSshHostKey = _hostKey.publicKeyAuthorized;
final fakeSshOtherPrivateKey = _hostKey.privateKeyPem;

class FakeSecretStore implements SecretStore {
  final secrets = <String, String>{};
  var failWrites = false;

  @override
  Future<String?> read(String account) async => secrets[account];

  @override
  Future<void> write(String account, String secret) async {
    if (failWrites) {
      throw const SecretStoreException('write', 1);
    }
    secrets[account] = secret;
  }

  @override
  Future<void> delete(String account) async {
    secrets.remove(account);
  }
}

/// Panels behind [fakePanelCertificate] (direct) or [fakeSshHostKey] (SSH).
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
  var settings = const PanelSettings();
  String? rawShareUrlOverride;
  var subscriptionBody = 'proxies:\n  - name: Tokyo\n    type: vless\n';
  String? subscriptionUserInfo;
  Uri? browserUri;

  PanelApi create(PanelServer server, PanelSecrets secrets) {
    final api = FakePanelApi._(this, server, secrets);
    apis.add(api);
    return api;
  }

  List<Override> overrides(SecretStore store) => [
    secretStoreProvider.overrideWithValue(store),
    panelApiFactoryProvider.overrideWithValue(create),
  ];
}

class FakePanelApi extends Fake implements PanelApi {
  FakePanelApi._(this._panels, this.server, this.secrets);

  final FakePanels _panels;
  final PanelServer server;
  final PanelSecrets secrets;
  var closed = false;

  String get token => secrets.token;

  String get privateKey => secrets.privateKey;

  @override
  String get url => server.isSsh ? 'http://${server.panelAddress}' : server.url;

  Future<T> _answer<T>(String call, T Function() value) async {
    if (_panels.failures[server.name] case final failure?) throw failure;
    if (server.isSsh) {
      if (server.sshHostKey != fakeSshHostKey) {
        throw const PanelSshException(PanelSshIssue.hostKeyMismatch);
      }
      if (secrets.privateKey.isEmpty) {
        throw const PanelSshException(PanelSshIssue.invalidKey);
      }
    } else {
      if (server.fingerprint.isEmpty) {
        throw const PanelCertificateException(presented: fakePanelCertificate);
      }
      if (server.fingerprint != fakePanelCertificate) {
        throw PanelCertificateException(
          presented: fakePanelCertificate,
          pinned: server.fingerprint,
        );
      }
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
  Future<PanelSettings> settings() =>
      _answer('settings', () => _panels.settings);

  @override
  Future<String> rawShareSubscriptionUrl(int visitorId) => _answer(
    'rawShare $visitorId',
    () => _panels.rawShareUrlOverride ?? '$url/sub/t$visitorId?format=myntra',
  );

  @override
  Future<String> subscriptionUrl(int visitorId) => _answer(
    'share $visitorId',
    () => '${server.url}/sub/t$visitorId?format=myntra',
  );

  @override
  Future<PanelSubscriptionPayload> fetchSubscription(String pathAndQuery) =>
      _answer(
        'fetchSub $pathAndQuery',
        () => (
          bytes: Uint8List.fromList(utf8.encode(_panels.subscriptionBody)),
          subscriptionUserInfo: _panels.subscriptionUserInfo,
        ),
      );

  @override
  Future<Uri> openBrowserUrl() => _answer(
    'openBrowser',
    () =>
        _panels.browserUri ??
        Uri.parse(server.isSsh ? 'http://127.0.0.1:45678/' : server.url),
  );

  @override
  void close() => closed = true;
}

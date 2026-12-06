import 'dart:convert';

import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _json(String text) =>
    json.decode(text) as Map<String, Object?>;

void main() {
  test(
    'PanelServer keeps only non-secret fields for direct and ssh servers',
    () {
      const direct = PanelServer(
        id: '1',
        name: 'Tokyo',
        url: 'https://panel.example.com/mintyx',
        fingerprint: 'ab',
      );
      final decodedDirect = PanelServer.fromJson(
        _json(json.encode(direct.toJson())),
      );
      expect(decodedDirect, direct);
      expect(direct.isSsh, isFalse);
      expect(direct.host, 'panel.example.com');
      expect(direct.isPlainHttp, isFalse);
      expect(direct.isPinned, isTrue);
      expect(
        PanelServer.fromJson(const {'id': '2', 'name': 'a', 'url': 'http://h'}),
        const PanelServer(id: '2', name: 'a', url: 'http://h'),
      );

      const ssh = PanelServer(
        id: '3',
        name: 'Osaka',
        transport: PanelTransport.ssh,
        sshHost: '203.0.113.7',
        sshPort: 2222,
        sshUser: 'mintyx-link',
        sshHostKey: 'ssh-ed25519 AAAA',
        panelAddress: '127.0.0.1:8088',
        visitorProfiles: {5: 9001},
      );
      final encodedSsh = _json(json.encode(ssh.toJson()));
      expect(encodedSsh.keys, isNot(contains('token')));
      expect(encodedSsh.keys, isNot(contains('privateKey')));
      expect(PanelServer.fromJson(encodedSsh), ssh);
      expect(ssh.isSsh, isTrue);
      expect(ssh.isPlainHttp, isFalse);
      expect(ssh.isPinned, isTrue);
      expect(ssh.host, '203.0.113.7');
    },
  );

  test('PanelSettings reads GET /api/settings', () {
    expect(
      PanelSettings.fromJson(
        _json('{"subscriptionBaseUrl": "https://sub.example.com"}'),
      ).subscriptionBaseUrl,
      'https://sub.example.com',
    );
    expect(PanelSettings.fromJson(const {}).subscriptionBaseUrl, isEmpty);
  });

  test('PanelStatus reads GET /api/status', () {
    final status = PanelStatus.fromJson(
      _json('''
        {"panelStartedAt": "2026-12-01T08:00:00Z", "lineCount": 4,
         "clientCount": 9, "activeClientCount": 7,
         "totalUp": 1073741824, "totalDown": 3221225472}
      '''),
    );
    expect(status.lineCount, 4);
    expect(status.clientCount, 9);
    expect(status.activeClientCount, 7);
    expect(status.total, 4294967296);
  });

  test('PanelEngine reads GET /api/engine', () {
    final engine = PanelEngine.fromJson(
      _json('''
        {"running": true, "pid": 812, "startedAt": "2026-12-01T08:00:05Z",
         "lastExit": "", "restarts": 2, "version": "25.10.15",
         "binaryFound": true, "naive": null}
      '''),
    );
    expect(engine.running, isTrue);
    expect(engine.version, '25.10.15');
    expect(engine.restarts, 2);
    expect(engine.startedAt, DateTime.utc(2026, 12, 1, 8, 0, 5));

    final stopped = PanelEngine.fromJson(
      _json('{"running": false, "startedAt": null, "binaryFound": false}'),
    );
    expect(stopped.running, isFalse);
    expect(stopped.startedAt, isNull);
    expect(stopped.version, isEmpty);
  });

  test('PanelLine reads a line from GET /api/lines', () {
    final line = PanelLine.fromJson(
      _json('''
        {"id": 3, "name": "东京直连", "protocol": "vless-reality",
         "port": 443, "enabled": false, "host": "", "listen": "",
         "createdAt": "2026-11-02T00:00:00Z",
         "reality": {"serverName": "example.com"}, "firewall": "open"}
      '''),
    );
    expect(line.id, 3);
    expect(line.name, '东京直连');
    expect(line.protocol, 'vless-reality');
    expect(line.port, 443);
    expect(line.enabled, isFalse);
  });

  test('PanelVisitor reads a client from GET /api/clients', () {
    final visitor = PanelVisitor.fromJson(
      _json('''
        {"id": 5, "name": "Alice", "disabled": "quota",
         "quotaBytes": 10737418240, "expiresAt": null,
         "usedUp": 100, "usedDown": 900, "quotaResetDay": 1,
         "nextResetAt": "2027-01-01T00:00:00Z", "exitId": 0,
         "hasHy2Secret": false, "lineIds": [1, 2]}
      '''),
    );
    expect(visitor.id, 5);
    expect(visitor.quotaBytes, 10737418240);
    expect(visitor.used, 1000);
    expect(visitor.isEnabled, isFalse);
    expect(visitor.canToggle, isFalse);
    expect(visitor.expiresAt, isNull);

    expect(
      PanelVisitor.fromJson(const {'id': 6, 'disabled': 'manual'}).canToggle,
      isTrue,
    );
    expect(PanelVisitor.fromJson(const {'id': 7}).isEnabled, isTrue);
  });
}

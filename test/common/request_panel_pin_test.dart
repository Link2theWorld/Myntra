import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/panel_client.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../helpers/preferences.dart';
import '../helpers/self_signed.dart';

const _fingerprint =
    '77c5047bfbbb6b0e7b4b17d9ee6c64d4b467801f3bfc9d77a6c22d9048d2fb29';

void main() {
  late HttpServer server;
  late String origin;

  setUpAll(() async {
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: '1.0.0',
      buildNumber: '1',
    );
    server = await bindSelfSigned();
    server.listen((request) async {
      request.response.write('subscription ${request.uri.path}');
      await request.response.close();
    });
    origin = 'https://127.0.0.1:${server.port}';
  });

  tearDownAll(() => server.close(force: true));

  setUp(() {
    final bindingOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    request.resetHttpClients();
    addTearDown(() {
      HttpOverrides.global = bindingOverrides;
      request.resetHttpClients();
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    globalState.container = container;
  });

  Future<void> pairPanel(String path, String fingerprint) => mockPreferences({
    'panel_servers': json.encode([
      PanelServer(
        id: 'tokyo',
        name: 'Tokyo',
        url: '$origin$path',
        fingerprint: fingerprint,
      ),
    ]),
  });

  test('a subscription takes the pin of the panel it is served under', () {
    const root = PanelServer(
      id: 'root',
      name: 'Root',
      url: 'https://panel.example.com',
    );
    const prefixed = PanelServer(
      id: 'prefixed',
      name: 'Prefixed',
      url: 'https://panel.example.com/mintyx',
      fingerprint: 'ab',
    );
    const other = PanelServer(
      id: 'other',
      name: 'Other',
      url: 'https://other.example.com:8443',
      fingerprint: 'cd',
    );
    String pin(String url) =>
        panelPinFor(const [root, prefixed, other], Uri.parse(url));

    expect(pin('https://panel.example.com/mintyx/sub/t?format=myntra'), 'ab');
    expect(pin('HTTPS://PANEL.example.com:443/mintyx/sub/t'), 'ab');
    expect(pin('https://panel.example.com/mintyx2/sub/t'), '');
    expect(pin('https://panel.example.com/sub/t'), '');
    expect(pin('https://other.example.com:8443/sub/t'), 'cd');
    expect(pin('https://other.example.com/sub/t'), '');
    expect(pin('http://other.example.com:8443/sub/t'), '');
    expect(pin('https://elsewhere.example.com/mintyx/sub/t'), '');
  });

  test('a subscription under a pinned panel downloads from behind its '
      'certificate, the first time and on every update', () async {
    await pairPanel('/mintyx', _fingerprint);
    final url = '$origin/mintyx/sub/t3?format=myntra';

    final text = await request.getTextResponseForUrl(url);
    final file = await request.getFileResponseForUrl(url);

    expect(text.data, 'subscription /mintyx/sub/t3');
    expect(utf8.decode(file.data!), 'subscription /mintyx/sub/t3');
  });

  test('the pin covers nothing outside the panel', () async {
    await pairPanel('/mintyx', _fingerprint);

    await expectLater(
      request.getTextResponseForUrl('$origin/mintyx2/sub/t3'),
      throwsA(isA<DioException>()),
    );
    await expectLater(
      request.getTextResponseForUrl('$origin/sub/t3'),
      throwsA(isA<DioException>()),
    );
  });

  test('a certificate other than the pinned one is refused', () async {
    await pairPanel('/mintyx', 'a' * 64);

    await expectLater(
      request.getTextResponseForUrl('$origin/mintyx/sub/t3'),
      throwsA(isA<DioException>()),
    );
  });
}

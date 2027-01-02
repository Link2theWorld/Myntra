import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/concord_home.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/core/desktop/concord.dart';
import 'package:fl_clash/core/desktop/concord_links.dart';
import 'package:fl_clash/core/desktop/concord_rpc.dart';
import 'package:fl_clash/core/desktop/concord_check.dart';
import 'package:fl_clash/core/method.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../plugins/code_forge/support.dart' show initEditorNative;
import 'fakes.dart';

/// Reads and writes only VLESS and, like Mynthe 0.1.2, leaves the rest out.
final class _LinkRpc extends Fake implements ConcordStreamRpc {
  @override
  Future<Map<String, Object?>> call(
    String method, [
    Map<String, Object?> params = const {},
    Duration timeout = Duration.zero,
  ]) async => switch (method) {
    'convert.encodeLinks' => {
      'links': [
        for (final proxy in params['proxies']! as List)
          if (proxy case {'type': 'vless', 'name': final String name})
            'vless://$name',
      ],
    },
    'convert.decodeLinks' => {
      'results': [
        for (final line in params['lines']! as List<String>)
          [
            if (line.startsWith('vless://'))
              {'name': line.substring(8), 'type': 'vless'},
          ],
      ],
    },
    'convert.subscription' => {
      'proxies': [
        for (final name in ['A', 'A'])
          <String, dynamic>{'name': name, 'type': 'ss'},
      ],
    },
    _ => throw UnimplementedError(method),
  };
}

void main() {
  if (Platform.isWindows) {
    setUpAll(initEditorNative);
  }
  late Directory home;
  late File profile;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('profile-');
    profile = await File(
      '${home.path}/test.yaml',
    ).writeAsString('mode: rule\n');
  });

  tearDown(() => home.delete(recursive: true));

  group('the links the Core does not read', () {
    Map<String, dynamic>? read(String link) =>
        normalizeConcordLinks([link], [<Object?>[]]).single.firstOrNull;

    test('name a proxy and its login, encoded either way', () {
      final encoded = base64.encode(utf8.encode('fixture:local:only'));
      for (final link in [
        'socks5://fixture:local%3Aonly@node.test:1080#A%20B',
        'socks5h://fixture:local%3Aonly@node.test:1080#A%20B',
        'socks://${encoded.replaceAll('=', '')}@node.test:1080#A%20B',
        'socks://${Uri.encodeComponent(encoded)}@node.test:1080#A%20B',
      ]) {
        expect(read(link), {
          ...{'name': 'A B', 'type': 'socks5'},
          ...{'server': 'node.test', 'port': '1080'},
          ...{'username': 'fixture', 'password': 'local:only'},
        }, reason: link);
      }
      expect(read('socks5://fixture@[2001:db8::1]:1080'), {
        ...{'name': '2001:db8::1:1080', 'type': 'socks5'},
        ...{'server': '2001:db8::1', 'port': '1080'},
        ...{'username': 'fixture', 'password': ''},
      });
      expect(read('http://node.test:8080'), {
        ...{'name': 'node.test:8080', 'type': 'http'},
        ...{'server': 'node.test', 'port': '8080'},
      });
      expect(read('https://node.test#TLS'), {
        ...{'name': 'TLS', 'type': 'http'},
        ...{'server': 'node.test', 'port': '443', 'tls': true},
      });
    });

    test('are nothing where they name no proxy', () {
      for (final link in [
        'socks5://broken',
        'socks5://127.0.0.1:65536',
        'https://node.test/sub',
        'https://node.test/?token=x',
        'http://',
      ]) {
        expect(read(link), isNull, reason: link);
      }
    });

    test('leave the Core its own', () {
      const node = {'type': 'vless', 'name': 'A'};
      expect(
        normalizeConcordLinks(
          ['vless://a', 'socks5://127.0.0.1:1#B'],
          [
            [node],
            <Object?>[],
          ],
        ).map((line) => line.single['name']),
        ['A', 'B'],
      );
      expect(
        () => normalizeConcordLinks(['socks5://127.0.0.1:1080'], []),
        throwsFormatException,
      );
    });

    test('are written back beside those of the Core', () async {
      const proxies = <Map<String, dynamic>>[
        {
          ...{'name': 'A B', 'type': 'socks5', 'server': '2001:db8::1'},
          ...{'port': '1080', 'username': 'me', 'password': 'local:only'},
        },
        {'name': 'V', 'type': 'vless'},
        {'name': 'D', 'type': 'direct'},
        {'name': 'T', 'type': 'http', 'server': 'a', 'port': 1, 'tls': true},
        {'name': 'N', 'type': 'http'},
      ];
      final links = await encodeConcordShareLinks(_LinkRpc(), proxies);
      expect(links, [
        'socks5://me:local%3Aonly@[2001:db8::1]:1080#A%20B',
        'vless://V',
        '',
        'https://a:1#T',
        '',
      ]);
      expect(read(links.first), proxies.first);
    });

    Future<List<String>> convert(String text) async => [
      for (final node in await convertConcordSubscription(
        _LinkRpc(),
        (await profile.writeAsString(text)).path,
      ))
        '${node['type']} ${node['name']}',
    ];

    test('keep their place in a subscription, however it is sent', () async {
      const links = [
        ...['# nodes', 'https://site.test', 'https://site.test/sub'],
        ...['socks5://127.0.0.1:1080#S', 'vless://V', '', ' vless://V '],
        ...['TUIC://id:word@node.test:1#T%20%E2%9C%93', 'ssr://YQ', 'ssr://Yg'],
        ...['http://127.0.0.1:8080', 'anytls://a#100%', 'vless://V-01'],
      ];
      const nodes = [
        ...['socks5 S', 'vless V', 'vless V-01', 'tuic:// T ✓'],
        ...['ssr:// ssr://', 'ssr:// ssr://-01', 'http 127.0.0.1:8080'],
        ...['anytls:// 100%', 'vless V-01-01'],
      ];
      final plain = links.join('\r\n');
      final encoded = base64Url.encode(utf8.encode(plain));
      for (final text in [
        plain,
        '\uFEFF$plain',
        encoded,
        encoded.replaceAll('=', ''),
        encoded.replaceAllMapped(RegExp('.{64}'), (line) => '${line[0]}\n'),
      ]) {
        expect(await convert(text), nodes, reason: text);
      }
    });

    test('are no subscription by themselves where none is read', () async {
      await expectLater(
        convert('tuic://a#T\nssr://YQ'),
        throwsA(
          isA<CoreMethodException>().having(
            (error) => error.code,
            'code',
            'no_supported_nodes',
          ),
        ),
      );
    });

    test('leave every other subscription to the Core', () async {
      for (final text in ['https://site.test', '{"servers": []}', '%%%']) {
        expect(await convert(text), ['ss A', 'ss A-01'], reason: text);
      }
    });
  });

  test(
    'Concord runs PowerShell from the absolute Windows system directory',
    () {
      const fallback =
          r'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe';
      for (final root in [null, '', 'Windows', r'\Windows', 'D:Windows']) {
        expect(concordPowerShellPath(root), fallback);
      }
      expect(
        concordPowerShellPath(r'D:\System Folder'),
        r'D:\System Folder\System32\WindowsPowerShell\v1.0\powershell.exe',
      );
    },
  );

  test('launch failure is not a successful validation', () async {
    final validator = ConcordDesktop('${home.path}/missing');
    await expectLater(
      validator.validate(profile.path),
      throwsA(isA<ProcessException>()),
    );
  });

  test(
    'invalid inline profiles are rejected before starting a process',
    () async {
      final core = ConcordDesktop('${home.path}/missing');
      for (final source in [
        'proxies: [',
        'proxies: []',
        'proxies: [null]',
        'proxies: [{name: A, type: http}]',
        'proxies: [{name: A, server: 127.0.0.1}]',
        'proxies: [{name: A, type: DIRECT, server: 127.0.0.1}]',
        'proxies: [{name: DIRECT, type: http, server: 127.0.0.1}]',
        'proxies: [&a {name: A, type: http, server: 127.0.0.1}, *a]',
      ]) {
        await profile.writeAsString(source);
        await expectLater(
          core.load(profile.path),
          throwsFormatException,
          reason: source,
        );
      }
    },
  );

  test(
    'missing Concord never starts an alternative core or edits the profile',
    () async {
      final core = ConcordDesktop('${home.path}/missing');
      const source =
          'proxies: [{name: A, type: http, server: 127.0.0.1, port: 8080}]';
      await profile.writeAsString(source);
      await expectLater(
        core.load(profile.path),
        throwsA(isA<ProcessException>()),
      );
      expect(await profile.readAsString(), source);
      await expectLater(
        ConcordCheck(core).run(),
        throwsA(isA<ProcessException>()),
      );
    },
  );

  test(
    'IPC path binds a named pipe address, arms PID gating, and cleans up on launch error',
    () async {
      final boundAddresses = <String>[];
      final servers = <FakeIpcServer>[];
      final core = ConcordDesktop(
        '${home.path}/missing',
        bind: (address) async {
          boundAddresses.add(address);
          final server = FakeIpcServer();
          servers.add(server);
          return server;
        },
      );

      await expectLater(
        core.validate(profile.path),
        throwsA(isA<ProcessException>()),
      );

      expect(boundAddresses, hasLength(1));
      expect(boundAddresses.single, startsWith(concordWindowsPipePrefix));
      expect(servers.single.expectPeerPidPendingCount, 1);
      expect(servers.single.closeCount, 1);
    },
  );
}

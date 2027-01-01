import 'package:fl_clash/core/concord/provider_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  const home = '/data/myntra';
  const http = {'type': 'http', 'url': 'https://lists.test/a'};
  const server = {'name': 'sg', 'type': 'ss', 'server': '192.0.2.1'};

  Map<String, dynamic> settle(
    Map<String, dynamic> config, {
    Set<String> downloaded = const {},
  }) => settleConcordProviders(
    config,
    home: home,
    isDownloaded: downloaded.contains,
  );

  Map<Object?, Object?> listOf(Map<String, dynamic> config, String section) =>
      (config[section] as Map)['a'] as Map;

  test('files are named from the working folder', () {
    final settled = settle({
      'proxies': const [server],
      'proxy-providers': {
        'a': {...http, 'path': '$home/providers/7/proxies/abc'},
      },
      'rule-providers': {
        'a': {'type': 'file', 'path': '$home/geodata/cn_ip.mrs'},
        'b': {'type': 'file', 'path': '/etc/hosts'},
        'c': const {'type': 'inline', 'payload': <String>[]},
      },
    });
    expect(
      listOf(settled, 'proxy-providers')['path'],
      'providers/7/proxies/abc',
    );
    final rules = settled['rule-providers'] as Map;
    expect((rules['a'] as Map)['path'], 'geodata/cn_ip.mrs');
    expect((rules['b'] as Map)['path'], '/etc/hosts');
    expect(rules['c'], const {'type': 'inline', 'payload': <String>[]});
  });

  test('only the first servers of a profile without any come directly', () {
    final lists = {
      'a': {...http, 'path': 'providers/a'},
    };
    final path = p.join(home, 'providers/a');
    expect(
      listOf(settle({'proxy-providers': lists}), 'proxy-providers')['proxy'],
      'DIRECT',
    );
    expect(
      listOf(
        settle({'proxy-providers': lists}, downloaded: {path}),
        'proxy-providers',
      ),
      isNot(contains('proxy')),
    );
    expect(
      listOf(
        settle({
          'proxies': const [server],
          'proxy-providers': lists,
        }),
        'proxy-providers',
      ),
      isNot(contains('proxy')),
    );
    expect(
      listOf(
        settle({
          'proxies': const [
            {'name': 'here', 'type': 'direct'},
          ],
          'proxy-providers': {
            'a': {...http, 'proxy': 'Myntra'},
          },
          'rule-providers': const {'a': http},
        }),
        'proxy-providers',
      )['proxy'],
      'Myntra',
    );
    expect(
      listOf(
        settle(const {
          'rule-providers': {'a': http},
        }),
        'rule-providers',
      ),
      http,
    );
  });
}

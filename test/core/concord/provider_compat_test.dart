import 'package:fl_clash/core/concord/inner_groups.dart';
import 'package:fl_clash/core/concord/provider_compat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  const home = '/data/myntra';
  const http = {'type': 'http', 'url': 'https://lists.test/a'};

  test('files are named from the working folder', () {
    final settled = settleConcordFiles({
      'proxy-providers': {
        'a': {...http, 'path': '$home/providers/7/proxies/abc'},
      },
      'rule-providers': {
        'a': {'type': 'file', 'path': '$home/geodata/cn_ip.mrs'},
        'b': {'type': 'file', 'path': '/etc/hosts'},
        'c': const {'type': 'inline', 'payload': <String>[]},
      },
    }, home: home);
    expect(
      ((settled['proxy-providers'] as Map)['a'] as Map)['path'],
      'providers/7/proxies/abc',
    );
    final rules = settled['rule-providers'] as Map;
    expect((rules['a'] as Map)['path'], 'geodata/cn_ip.mrs');
    expect((rules['b'] as Map)['path'], '/etc/hosts');
    expect(rules['c'], const {'type': 'inline', 'payload': <String>[]});
  });

  test('a list is missing until its file is there', () {
    final config = {
      'proxy-providers': {
        'here': {...http, 'path': 'providers/here'},
        'gone': {...http, 'path': 'providers/gone'},
        'file': const {'type': 'file', 'path': 'providers/file'},
        'inline': const {'type': 'inline', 'payload': <Object>[]},
      },
    };
    expect(
      missingConcordLists(
        config,
        home: home,
        isDownloaded: {p.join(home, 'providers/here')}.contains,
      ),
      ['gone'],
    );
    expect(
      missingConcordLists(const {}, home: home, isDownloaded: (_) => false),
      isEmpty,
    );
  });

  test('a first list waits at a group that starts out at a server', () {
    final settled = settleConcordFirstLists(
      {
        'proxy-providers': {
          'unnamed': http,
          'ours': {...http, 'proxy': concordDownloadGroup},
          'named': {...http, 'proxy': 'DIRECT'},
          'here': http,
        },
        'proxy-groups': const [
          {'name': 'Mine'},
        ],
      },
      const ['unnamed', 'ours', 'named'],
    );
    expect(
      {
        for (final MapEntry(:key, :value)
            in (settled['proxy-providers'] as Map).entries)
          key: (value as Map)['proxy'],
      },
      {
        'unnamed': concordFirstListGroup,
        'ours': concordFirstListGroup,
        'named': 'DIRECT',
        'here': null,
      },
    );
    final groups = settled['proxy-groups'] as List;
    expect(groups.first, const {'name': 'Mine'});
    expect((groups.last as Map)['proxies'], ['Myntra', 'DIRECT']);
  });

  test(
    'only a Core without a server has its first list come directly',
    () async {
      Future<String> sync(
        List<String> types,
        String now, [
        String? group,
      ]) async {
        final picked = <Object?>[];
        final hasServer = await syncConcordFirstLists((method, params) async {
          if (method == 'proxy.select') picked.add(params['proxy']);
          return {
            'nodes': [
              for (final type in types) {'name': type, 'type': type},
            ],
            'groups': [
              {'name': group ?? concordFirstListGroup, 'now': now},
            ],
          };
        });
        return '$hasServer $picked';
      }

      const builtIn = ['Direct', 'Reject'];
      const served = [...builtIn, 'Vless'];
      expect(await sync(builtIn, 'Myntra'), 'false [DIRECT]');
      expect(await sync(builtIn, 'DIRECT'), 'false []');
      expect(await sync(builtIn, 'Myntra', 'Mine'), 'false []');
      expect(await sync(served, 'DIRECT'), 'true [Myntra]');
      expect(await sync(served, 'Myntra'), 'true []');
    },
  );
}

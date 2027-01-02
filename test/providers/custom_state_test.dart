import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the servers a manual profile declares', () {
    const landing = ProxyGroup(
      id: 3,
      name: 'Landing',
      type: GroupType.Selector,
      proxies: ['Home', 'Work'],
    );
    const relay = ProxyGroup(
      id: 4,
      name: 'Relay',
      type: GroupType.Selector,
      proxies: ['Node'],
    );
    const home = CustomProxy(id: 9, definition: {'name': 'Home', 'type': 'ss'});
    const work = CustomProxy(
      id: 10,
      definition: {'name': 'Work', 'type': 'ss', 'dialer-proxy': 'Node'},
    );
    const unnamed = CustomProxy(
      id: 12,
      definition: {'name': 'Unnamed', 'type': 'ss'},
    );

    List<Map<String, dynamic>> payload(
      List<CustomProxy> proxies,
      Map<int, String> dialers,
      List<ProxyGroup> groups,
    ) => appProxiesPayload(proxies, dialers: dialers, groups: groups);

    Map<String, dynamic> server(String name, [String? dialer]) => {
      'name': name,
      'type': 'ss',
      'dialer-proxy': ?dialer,
    };

    test('are those a group lists, with the dialers of the profile only', () {
      expect(payload([home, work, unnamed], {9: 'Relay'}, [landing, relay]), [
        server('Home', 'Relay'),
        server('Work'),
      ]);
    });

    test('lose a dialer that leads back to them', () {
      for (final (why, dialers, groups) in [
        ('through itself', {9: 'Home'}, [landing]),
        ('through a group', {9: 'Landing'}, [landing]),
        ('through each other', {9: 'Work', 10: 'Home'}, [landing]),
        (
          'through the dialer of another',
          {9: 'Work', 10: 'Outer'},
          [
            landing,
            const ProxyGroup(
              id: 5,
              name: 'Outer',
              type: GroupType.Selector,
              proxies: ['Home'],
            ),
          ],
        ),
      ]) {
        expect(payload([home, work], dialers, groups), [
          server('Home'),
          server('Work'),
        ], reason: why);
      }
    });

    test('keep a dialer whose way ends elsewhere', () {
      expect(
        payload([home, work], {9: 'Work', 10: 'Relay'}, [landing, relay]),
        [server('Home', 'Work'), server('Work', 'Relay')],
      );
    });

    test('are in a group that takes every proxy in, unless it filters', () {
      const all = ProxyGroup(
        id: 6,
        name: 'All',
        type: GroupType.Selector,
        includeAllProxies: true,
      );
      expect(
        payload([home, unnamed], {9: 'All', 12: 'Relay'}, [all, landing]),
        [server('Home')],
      );
      expect(
        payload([home], {9: 'All'}, [all.copyWith(filter: 'x'), landing]),
        [server('Home', 'All')],
      );
    });
  });

  test('a server takes a name of its own', () {
    final taken = {...reservedCustomProxyNames, 'Home'};

    expect(freeProxyName('Home', taken), 'Home-01');
    expect(freeProxyName('Home', taken), 'Home-02');
    expect(freeProxyName('DIRECT', taken), 'DIRECT-01');
    for (final name in ['', '-01', null]) {
      expect(linkProxyName({'name': name, 'server': 'a.example'}), 'a.example');
    }
    expect(linkProxyName({'name': ' Home '}), 'Home');
  });
}

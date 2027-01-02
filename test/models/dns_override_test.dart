import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:test/test.dart';

ProfileOverrides _decode(Map<String, Object?> json) {
  return ProfileOverrides.fromJson(
    jsonDecode(jsonEncode(json)) as Map<String, Object?>,
  );
}

void main() {
  test('DnsOverrideKey names every key of the core DNS section', () {
    final source = File('core/Clash.Meta/config/config.go').readAsStringSync();
    Iterable<String> yamlKeysOf(String struct) {
      final body = RegExp(
        'type $struct struct {([^}]*)}',
      ).firstMatch(source)!.group(1)!;
      return RegExp(
        r'yaml:"([^",]+)',
      ).allMatches(body).map((match) => match.group(1)!);
    }

    expect(DnsOverrideKey.values.map((key) => key.path).toSet(), {
      for (final key in yamlKeysOf('RawDNS'))
        if (key != DnsOverrideKey.fallbackFilterSection) key,
      for (final key in yamlKeysOf('RawFallbackFilter'))
        '${DnsOverrideKey.fallbackFilterSection}.$key',
    });
  });

  test('the model defaults match the core\'s, GeoIP code aside', () {
    final source = File('core/Clash.Meta/config/config.go').readAsStringSync();
    final body = RegExp(
      r'DNS: RawDNS\{([\s\S]*?)\n\t\t\},',
    ).firstMatch(source)!.group(1)!;
    String valueOf(String field) =>
        RegExp('\\b$field:\\s*(.+),').firstMatch(body)!.group(1)!.trim();
    String stringOf(String field) => jsonDecode(valueOf(field)) as String;
    List<String> stringsOf(String field) => [
      for (final match in RegExp(r'"([^"]*)"').allMatches(
        RegExp(
          '\\b$field:\\s*\\[\\]string\\{([^}]*)\\}',
        ).firstMatch(body)!.group(1)!,
      ))
        match.group(1)!,
    ];

    expect(valueOf('Enable'), '${defaultDns.enable}');
    expect(valueOf('IPv6'), '${defaultDns.ipv6}');
    expect(valueOf('UseHosts'), '${defaultDns.useHosts}');
    expect(valueOf('UseSystemHosts'), '${defaultDns.useSystemHosts}');
    expect(valueOf('IPv6Timeout'), '${defaultDns.ipv6Timeout}');
    expect(valueOf('FakeIPTTL'), '${defaultDns.fakeIpTtl}');
    expect(valueOf('GeoIP'), '${defaultDns.fallbackFilter.geoip}');
    expect(valueOf('EnhancedMode'), 'C.DNSMapping');
    expect(defaultDns.enhancedMode, DnsMode.redirHost);
    expect(valueOf('FakeIPFilterMode'), 'C.FilterBlackList');
    expect(defaultDns.fakeIpFilterMode, FakeIpFilterMode.blacklist);
    expect(stringOf('FakeIPRange'), defaultDns.fakeIpRange);
    expect(stringOf('GeoIPCode'), isNotEmpty);
    expect(stringsOf('FakeIPFilter'), defaultDns.fakeIpFilter);
    expect(stringsOf('DefaultNameserver'), defaultDns.defaultNameserver);
    expect(stringsOf('NameServer'), defaultDns.nameserver);
    expect(body, isNot(contains('Listen:')));
    expect(body, isNot(contains('FakeIPRange6:')));
    expect(
      defaultDns.overrideJson({
        DnsOverrideKey.listen,
        DnsOverrideKey.fakeIpRange6,
        DnsOverrideKey.fallbackFilterGeoipCode,
      }),
      {
        'listen': '',
        'fake-ip-range6': '',
        'fallback-filter': {'geoip-code': ''},
      },
    );
  });

  group('Dns.overrideJson', () {
    test('emits only the selected keys in model order', () {
      const dns = Dns(listen: ':53', nameserver: ['1.1.1.1']);
      final json = dns.overrideJson({
        DnsOverrideKey.nameserver,
        DnsOverrideKey.listen,
      });

      expect(json.keys.toList(), ['listen', 'nameserver']);
      expect(json['nameserver'], ['1.1.1.1']);
      expect(json['listen'], ':53');
    });

    test('nests fallback filter keys and splits policy servers', () {
      const dns = Dns(
        nameserverPolicy: {'geosite:cn': 'a, b', 'x.com': '1.1.1.1'},
        fallbackFilter: FallbackFilter(geoipCode: 'US'),
      );
      final json = dns.overrideJson({
        DnsOverrideKey.nameserverPolicy,
        DnsOverrideKey.fallbackFilterGeoipCode,
      });

      expect(json['fallback-filter'], {'geoip-code': 'US'});
      expect(json['nameserver-policy'], {
        'geosite:cn': ['a', 'b'],
        'x.com': '1.1.1.1',
      });
    });

    test('is empty without keys', () {
      expect(const Dns().overrideJson({}), isEmpty);
    });
  });

  group('mergeDnsOverride', () {
    test('keeps the fallback filter keys the override does not name', () {
      final merged = mergeDnsOverride(
        {
          'enable': true,
          'fallback-filter': {
            'geoip': false,
            'domain': ['keep.me'],
          },
        },
        {
          'fallback-filter': {'geoip': true},
        },
      );

      expect(merged['enable'], true);
      expect(merged['fallback-filter'], {
        'geoip': true,
        'domain': ['keep.me'],
      });
    });

    test('replaces policy maps whole', () {
      final merged = mergeDnsOverride(
        {
          'nameserver-policy': {'a.com': '9.9.9.9', 'b.com': '8.8.8.8'},
        },
        {
          'nameserver-policy': {'a.com': '1.1.1.1'},
        },
      );

      expect(merged['nameserver-policy'], {'a.com': '1.1.1.1'});
    });

    test('replaces lists whole', () {
      final merged = mergeDnsOverride(
        {
          'nameserver': ['9.9.9.9', '8.8.8.8'],
        },
        {
          'nameserver': ['1.1.1.1'],
        },
      );

      expect(merged['nameserver'], ['1.1.1.1']);
    });
  });

  group('ProfileOverrides.dnsOverrideKeys', () {
    test('round-trips as key paths', () {
      const config = ProfileOverrides(
        dnsOverrideKeys: {
          DnsOverrideKey.fallbackFilterGeoip,
          DnsOverrideKey.nameserver,
        },
      );
      final json = config.toJson();

      expect(json['dns-override-keys'], [
        'fallback-filter.geoip',
        'nameserver',
      ]);
      expect(_decode(json).dnsOverrideKeys, config.dnsOverrideKeys);
    });

    test('a fresh config overrides nothing', () {
      expect(const ProfileOverrides().dnsOverrideKeys, isEmpty);
    });

    test('the baseline a profile without DNS is given stays minimal', () {
      expect(baselineDns.overrideJson(baselineDnsOverrideKeys), {
        'enable': true,
        'enhanced-mode': 'fake-ip',
        'nameserver': baselineDns.nameserver,
      });
    });

    test('a key this build does not know is dropped, not the config', () {
      final json = const ProfileOverrides(
        tunOverrideKeys: {TunOverrideKey.mtu},
      ).toJson();
      json['dns-override-keys'] = ['nameserver', 'key-from-a-newer-build'];
      final config = _decode(json);

      expect(config.dnsOverrideKeys, {DnsOverrideKey.nameserver});
      expect(config.tunOverrideKeys, {TunOverrideKey.mtu});
    });
  });

  test('ProfileOverrides names the rule sets its picked policies match', () {
    const overrides = ProfileOverrides(
      dns: Dns(
        nameserverPolicy: {
          'rule-set:cn,private': '223.5.5.5',
          'geosite:gfw': '8.8.8.8',
        },
        proxyServerNameserverPolicy: {'RULE-SET:proxy': '1.1.1.1'},
      ),
      dnsOverrideKeys: {DnsOverrideKey.nameserverPolicy},
    );

    expect(overrides.ruleSets, {'cn', 'private'});
    expect(
      overrides
          .copyWith(
            dnsOverrideKeys: {
              DnsOverrideKey.nameserverPolicy,
              DnsOverrideKey.proxyServerNameserverPolicy,
            },
          )
          .ruleSets,
      {'cn', 'private', 'proxy'},
    );
    expect(overrides.copyWith(dnsOverrideKeys: {}).ruleSets, isEmpty);
  });

  group('ProxyProviderOptions', () {
    test('writes nothing until an option is set', () {
      expect(const ProxyProviderOptions().definition, isEmpty);
      expect(const ProxyProviderOptions(filter: 'HK').definition, {
        'filter': 'HK',
      });
    });

    test('a health check always names a url, so the core runs it', () {
      const options = ProxyProviderOptions(
        healthCheck: ProviderHealthCheck(timeout: 3000, lazy: false),
      );

      expect(options.definition, {
        'health-check': {
          'enable': true,
          'url': 'https://www.gstatic.com/generate_204',
          'timeout': 3000,
          'lazy': false,
        },
      });
    });

    test('text options left empty write nothing', () {
      const options = ProxyProviderOptions(
        healthCheck: ProviderHealthCheck(url: '', expectedStatus: ''),
        proxyOverride: ProviderOverride(
          additionalPrefix: '',
          additionalSuffix: '',
        ),
      );

      expect(options.definition, isEmpty);
      expect(options.copyWith.healthCheck(timeout: 3000).definition, {
        'health-check': {
          'enable': true,
          'url': 'https://www.gstatic.com/generate_204',
          'timeout': 3000,
        },
      });
    });

    test('writes only the overrides that are set, as the core names them', () {
      const options = ProxyProviderOptions(
        proxyOverride: ProviderOverride(
          additionalPrefix: 'HK-',
          udp: false,
          ipVersion: IpVersion.ipv4Prefer,
        ),
      );

      expect(options.definition, {
        'override': {
          'additional-prefix': 'HK-',
          'udp': false,
          'ip-version': 'ipv4-prefer',
        },
      });
    });

    test('survives a round trip through the profile overrides', () {
      const overrides = ProfileOverrides(
        proxyProviders: {
          'sub': ProxyProviderOptions(
            healthCheck: ProviderHealthCheck(url: 'https://example.com'),
            proxyOverride: ProviderOverride(
              skipCertVerify: true,
              ipVersion: IpVersion.ipv6Prefer,
            ),
          ),
        },
      );

      final decoded = ProfileOverrides.fromJson(
        jsonDecode(jsonEncode(overrides.toJson())) as Map<String, Object?>,
      );

      expect(decoded, overrides);
    });
  });
}

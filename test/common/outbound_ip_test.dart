import 'dart:convert';

import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/outbound_ip.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockCore extends Mock implements CoreHandlerInterface {}

void main() {
  setUpAll(() {
    registerFallbackValue(const OutboundIpParams(timeout: 0));
  });

  late _MockCore core;
  late CoreController controller;

  setUp(() {
    core = _MockCore();
    controller = CoreController.scoped(core);
  });

  group('lookupOutboundIp', () {
    test('hands the Core every source and parses the one that won', () async {
      late OutboundIpParams sent;
      when(() => core.outboundIp(any())).thenAnswer((invocation) async {
        sent = invocation.positionalArguments.single as OutboundIpParams;
        return const OutboundIpResult(
          url: 'https://www.cloudflare.com/cdn-cgi/trace',
          body: 'fl=1\nip=203.0.113.7\nloc=US\n',
        );
      });

      final ipInfo = parseOutboundIp(
        await lookupOutboundIp(controller, 'HK-01'),
      );

      expect(sent.urls, ipInfoSources.keys.toList());
      expect(sent.proxyName, 'HK-01');
      expect(sent.timeout, outboundIpTimeoutDuration.inMilliseconds);
      expect(ipInfo, const IpInfo(ip: '203.0.113.7', countryCode: 'US'));
    });

    test('parses whichever source answered, not just the first', () async {
      when(() => core.outboundIp(any())).thenAnswer(
        (_) async => OutboundIpResult(
          url: 'https://api.country.is',
          body: jsonEncode({'ip': '198.51.100.4', 'country': 'DE'}),
        ),
      );

      final ipInfo = parseOutboundIp(
        await lookupOutboundIp(controller, 'DE-01'),
      );

      expect(ipInfo, const IpInfo(ip: '198.51.100.4', countryCode: 'DE'));
    });

    test('gives up on an error, an empty body or an unparseable one', () async {
      final answers = <OutboundIpResult>[
        const OutboundIpResult(error: 'timeout'),
        const OutboundIpResult(url: 'https://api.country.is'),
        const OutboundIpResult(url: 'https://api.country.is', body: 'garbage'),
        const OutboundIpResult(
          url: 'https://unknown.example',
          body: 'ip=1.2.3.4',
        ),
      ];
      when(
        () => core.outboundIp(any()),
      ).thenAnswer((_) async => answers.removeAt(0));

      for (var attempt = 0; attempt < 4; attempt++) {
        expect(
          parseOutboundIp(await lookupOutboundIp(controller, 'HK-01')),
          isNull,
        );
      }
    });
  });
}

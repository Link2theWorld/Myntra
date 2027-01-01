import 'dart:io';

import 'package:fl_clash/core/concord/china_geodata.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('china_geodata', () {
    test('builds China-direct rule providers and rule lines', () {
      final providers = buildChinaDirectRuleProviders(
        cnDomainMrsPath: '/tmp/cn_domain.mrs',
        cnIpMrsPath: '/tmp/cn_ip.mrs',
      );
      expect(
        providers.keys,
        containsAll([
          concordTencentProvider,
          concordCnDomainProvider,
          concordCnIpProvider,
        ]),
      );
      expect(providers[concordCnDomainProvider]?['format'], 'mrs');
      expect(providers[concordCnIpProvider]?['behavior'], 'ipcidr');

      final lines = buildChinaDirectRuleLines(hasCnDomain: true, hasCnIp: true);
      expect(lines.where((line) => !line.startsWith('AND,')), [
        'RULE-SET,$concordCnDomainProvider,DIRECT',
        'RULE-SET,$concordCnIpProvider,DIRECT,no-resolve',
        'RULE-SET,$concordTencentProvider,DIRECT,no-resolve',
      ]);
    });

    test('keeps the UDP browsers send to China off the direct route', () {
      final lines = buildChinaDirectRuleLines(
        hasCnDomain: true,
        hasCnIp: true,
        refusal: 'Refusal',
      );
      const china =
          '(OR,((RULE-SET,$concordCnDomainProvider),'
          '(RULE-SET,$concordCnIpProvider,no-resolve),'
          '(RULE-SET,$concordTencentProvider,no-resolve)))';
      final pattern = RegExp(
        r'\(PROCESS-NAME-REGEX,\(\?i\)(\^.*\$)\)\),Refusal$',
      ).firstMatch(lines.first)![1]!;
      final browsers = '(PROCESS-NAME-REGEX,(?i)$pattern)';
      expect(lines.take(3), [
        'AND,((DST-PORT,443),(NETWORK,UDP),$china,$browsers),Refusal',
        'AND,((NETWORK,UDP),$china,$browsers),Myntra UDP',
        'AND,((NETWORK,UDP),$china,$browsers),Refusal',
      ]);
      expect(lines.skip(3), everyElement(contains(',DIRECT')));

      final isBrowser = RegExp(pattern, caseSensitive: false).hasMatch;
      for (final name in [
        'Google Chrome',
        'Google Chrome Helper (Renderer)',
        'chrome.exe',
        'Safari',
        'com.apple.WebKit.Networking',
        'Arc',
        'arc.exe',
        'firefox-bin',
      ]) {
        expect(isBrowser(name), isTrue, reason: name);
      }
      for (final name in ['curl', 'arcade', 'WeChat', 'arcXexe', 'my arc']) {
        expect(isBrowser(name), isFalse, reason: name);
      }
    });

    test('knows the browsers the Go core knows', () async {
      final source = await File('core/china_geodata.go').readAsString();
      final list = RegExp(
        r'var browserProcesses = \[\]string\{(.*?)\n\}',
        dotAll: true,
      ).firstMatch(source)![1]!;
      expect(
        RegExp('"(.*?)"').allMatches(list).map((match) => match[1]),
        concordBrowserProcesses,
      );
    });

    test('stages China geodata only when both MRS files exist', () async {
      final root = await Directory.systemTemp.createTemp('myntra-geodata-');
      addTearDown(() async {
        if (await root.exists()) await root.delete(recursive: true);
      });

      final src = await Directory('${root.path}/src').create();
      final home = await Directory('${root.path}/home').create();

      final missing = await stageChinaGeodata(homeDir: home, sourceDir: src);
      expect(missing.cnDomainPath, isNull);
      expect(missing.cnIpPath, isNull);

      await File('${src.path}/cn_domain.mrs').writeAsBytes([1, 2, 3]);
      await File('${src.path}/cn_ip.mrs').writeAsBytes([4, 5, 6]);

      final staged = await stageChinaGeodata(homeDir: home, sourceDir: src);
      expect(staged.cnDomainPath, isNotNull);
      expect(staged.cnIpPath, isNotNull);
      expect(await File(staged.cnDomainPath!).readAsBytes(), [1, 2, 3]);
      expect(await File(staged.cnIpPath!).readAsBytes(), [4, 5, 6]);
    });
  });
}

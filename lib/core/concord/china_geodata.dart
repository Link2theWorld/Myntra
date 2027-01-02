import 'dart:io';

import 'tencent_abroad.dart';
import 'udp_pair.dart';

const concordCnDomainProvider = 'myntra-cn-domain';
const concordCnIpProvider = 'myntra-cn-ip';
const concordTencentProvider = 'myntra-tencent';

/// As `*` and plain text, and in any case: a Mac says `Google Chrome`.
const concordBrowserProcesses = <String>[
  '*browser*',
  '*chrome*',
  '*chromium*',
  '*firefox*',
  '*msedge*',
  '*safari*',
  '*vivaldi*',
  '360se*',
  '2345explorer*',
  'arc',
  'arc helper*',
  'arc.exe',
  'brave*',
  'chatgpt atlas*',
  'com.apple.webkit*',
  'com.duckduckgo*',
  'com.microsoft.emmx*',
  'com.opera*',
  'com.tencent.mtt*',
  'com.ucmobile*',
  'comet*',
  'dia',
  'dia helper*',
  'dia.exe',
  'duckduckgo*',
  'iexplore*',
  'librewolf*',
  'liebao*',
  'mark.via*',
  'maxthon*',
  'microsoft edge*',
  'opera*',
  'orion*',
  'plugin-container*',
  'quark',
  'quark helper*',
  'quark.exe',
  'sogouexplorer*',
  'thorium*',
  'waterfox*',
  'zen*',
];

Map<String, Map<String, dynamic>> buildChinaDirectRuleProviders({
  String? cnDomainMrsPath,
  String? cnIpMrsPath,
}) {
  final providers = <String, Map<String, dynamic>>{
    concordTencentProvider: {
      'type': 'inline',
      'behavior': 'ipcidr',
      'payload': tencentAbroadPrefixes,
    },
  };
  if (cnDomainMrsPath != null && cnDomainMrsPath.isNotEmpty) {
    providers[concordCnDomainProvider] = {
      'type': 'file',
      'behavior': 'domain',
      'format': 'mrs',
      'path': cnDomainMrsPath,
    };
  }
  if (cnIpMrsPath != null && cnIpMrsPath.isNotEmpty) {
    providers[concordCnIpProvider] = {
      'type': 'file',
      'behavior': 'ipcidr',
      'format': 'mrs',
      'path': cnIpMrsPath,
    };
  }
  return providers;
}

List<String> buildChinaDirectRuleLines({
  required bool hasCnDomain,
  required bool hasCnIp,
  String refusal = 'REJECT',
}) {
  return [
    ..._buildBrowserUdpRuleLines(
      hasCnDomain: hasCnDomain,
      hasCnIp: hasCnIp,
      refusal: refusal,
    ),
    if (hasCnDomain) 'RULE-SET,$concordCnDomainProvider,DIRECT',
    if (hasCnIp) 'RULE-SET,$concordCnIpProvider,DIRECT,no-resolve',
    'RULE-SET,$concordTencentProvider,DIRECT,no-resolve',
  ];
}

/// WebRTC shows a page the address its UDP leaves from, so a browser's never
/// goes direct. QUIC is refused rather than carried: the browser then loads the
/// site over TCP, which does go direct.
List<String> _buildBrowserUdpRuleLines({
  required bool hasCnDomain,
  required bool hasCnIp,
  required String refusal,
}) {
  final china = [
    if (hasCnDomain) '(RULE-SET,$concordCnDomainProvider)',
    if (hasCnIp) '(RULE-SET,$concordCnIpProvider,no-resolve)',
    '(RULE-SET,$concordTencentProvider,no-resolve)',
  ].join(',');
  final browsers = [
    for (final pattern in concordBrowserProcesses)
      pattern.split('*').map(RegExp.escape).join('.*'),
  ].join('|');
  final udp =
      '(NETWORK,UDP),(OR,($china)),'
      '(PROCESS-NAME-REGEX,(?i)^(?:$browsers)\$)';
  return [
    'AND,((DST-PORT,443),$udp),$refusal',
    'AND,($udp),$concordUdpCarrierGroup',
    'AND,($udp),$refusal',
  ];
}

Future<({String? cnDomainPath, String? cnIpPath})> stageChinaGeodata({
  required Directory homeDir,
  required Directory sourceDir,
}) async {
  final cnDomainSrc = File('${sourceDir.path}/cn_domain.mrs');
  final cnIpSrc = File('${sourceDir.path}/cn_ip.mrs');
  if (!await cnDomainSrc.exists() || !await cnIpSrc.exists()) {
    return (cnDomainPath: null, cnIpPath: null);
  }
  final targetDir = Directory('${homeDir.path}/geodata');
  await targetDir.create(recursive: true);
  final cnDomainDst = await cnDomainSrc.copy('${targetDir.path}/cn_domain.mrs');
  final cnIpDst = await cnIpSrc.copy('${targetDir.path}/cn_ip.mrs');
  return (cnDomainPath: cnDomainDst.path, cnIpPath: cnIpDst.path);
}

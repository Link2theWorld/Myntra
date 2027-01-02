import 'dart:convert';

import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/common/site_rule_store.dart';
import 'package:fl_clash/core/concord/china_geodata.dart';
import 'package:fl_clash/models/site_rule.dart';

final _browsers = [
  for (final pattern in concordBrowserProcesses)
    '(PROCESS-NAME-WILDCARD,$pattern)',
].join(',');

/// Keeps the long list of browsers out of what a test spells out.
String withoutBrowsers(String line) =>
    line.replaceAll('(OR,($_browsers))', '(browsers)');

SiteOutbounds outboundsFrom(Map<String, Object?> json) => SiteOutbounds(
  servers: [
    for (final server in json['servers'] as List? ?? const [])
      (
        name: (server as Map)['name'] as String,
        type: server['type'] as String,
        server: server['server'] as String?,
        port: server['port'] as int?,
      ),
  ],
  groups: [
    for (final group in json['groups'] as List? ?? const [])
      (
        name: (group as Map)['name'] as String,
        type: group['type'] as String,
        members: (group['members'] as List? ?? const []).cast(),
        runtime: group['runtime'] == true,
        excludes: group['excludes'] == true,
      ),
  ],
  nested: json['nested'] == true,
  matchTarget: json['match'] as String?,
);

class MemorySiteRules extends SiteRuleStore {
  MemorySiteRules([this.rules = const SiteRules()])
    : super(() => throw StateError('no files'));

  SiteRules rules;

  @override
  Future<KeptSiteRules> load() async =>
      (rules: rules, damaged: false, lostBlock: false);

  @override
  Future<bool> save(SiteRules rules) async {
    this.rules = rules;
    return true;
  }
}

/// Takes nothing in until [full] is false.
class FullDiskSiteRules extends MemorySiteRules {
  bool full = true;
  int saves = 0;

  @override
  Future<bool> save(SiteRules rules) async {
    saves++;
    return !full && await super.save(rules);
  }
}

Object? sitesIn(String config) {
  final comment = RegExp(r'^# myntra-sites: v1\.(\S+)\n').firstMatch(config);
  return comment == null
      ? null
      : jsonDecode(utf8.decode(base64Url.decode(comment[1]!)));
}

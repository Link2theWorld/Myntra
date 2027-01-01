import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/site_rule_plan.dart';
import 'package:fl_clash/core/concord/policy_builder.dart';
import 'package:fl_clash/models/site_rule.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/site_rules.dart';

const _path = 'test/fixtures/site_rules.json';

/// How a run names where the lines of a plan go. The first two are on desktop,
/// the second for a profile that keeps rules of its own.
const _runs = ['guarded', 'own', 'mobile'];

Object? _without(Object? value) => switch (value) {
  final Map value => value.map((key, item) => MapEntry(key, _without(item))),
  final List value => value.map(_without).toList(),
  final String value => withoutBrowsers(value),
  _ => value,
};

String? _nameOf(String run, String end, {required String home}) {
  final isOwn = run == 'own';
  final isMobile = run == 'mobile';
  return switch (end) {
    SiteEnd.refuse => run == 'guarded' ? 'Myntra REFUSAL' : 'REJECT',
    SiteEnd.reject => 'REJECT',
    SiteEnd.home => isOwn ? home : concordLockdownGroup,
    SiteEnd.udp => isOwn ? null : 'Myntra UDP',
    SiteEnd.guard =>
      isMobile
          ? 'Safeguard'
          : isOwn
          ? home
          : concordLockdownGroup,
    SiteEnd.direct => 'DIRECT',
    _ =>
      isMobile
          ? 'Myntra Site ${end.substring(1)}'
          : 'Myntra REFUSAL ${end.substring(1)}',
  };
}

Map<String, Object?> _outcomeOf(Map<String, Object?> sample, String run) {
  final outbounds = sample['outbounds']! as Map<String, Object?>;
  final plan = planSiteRules(
    SiteRules.read(
      jsonEncode({'format': 1, ...sample['rules']! as Map<String, Object?>}),
    )!.rules,
    profileId: sample['profile']! as int,
    outbounds: outboundsFrom(outbounds),
    isMobile: run == 'mobile',
  );
  List<String> render(List<SiteLine> lines) => renderSiteLines(
    lines,
    exposed: run == 'own',
    nameOf: (end) => _nameOf(run, end, home: outbounds['match']! as String),
  );
  return {
    'plan': _without(plan.toJson()),
    'site': _without(render(plan.site)),
    'frozen': render(plan.frozen),
    'states': {
      for (final MapEntry(:key, :value) in plan.states.entries)
        '$key': [
          value.status.name,
          if (value.blocked) 'blocked',
          if (value.waiting) 'waiting',
        ].join(' '),
    },
  };
}

void main() {
  final samples = (jsonDecode(File(_path).readAsStringSync()) as List)
      .cast<Map<String, Object?>>();

  for (final sample in samples) {
    test('${sample['name']}', () {
      expect(
        {for (final run in _runs) run: _outcomeOf(sample, run)},
        sample['outcomes'],
        reason: 'flutter test --update-goldens records them again',
      );
    }, skip: autoUpdateGoldenFiles);
  }

  test('no server and no group that is direct makes a line that is', () {
    for (final sample in samples.take(4)) {
      for (final run in _runs) {
        final {'site': site as List, 'frozen': frozen as List} = _outcomeOf(
          sample,
          run,
        );
        for (final line in [...site, ...frozen]) {
          expect(line, isNot(contains('DIRECT')), reason: '$run $sample');
        }
      }
    }
  });

  test('samples are recorded', () {
    for (final sample in samples) {
      sample['outcomes'] = {
        for (final run in _runs) run: _outcomeOf(sample, run),
      };
    }
    const encoder = JsonEncoder.withIndent('  ');
    File(_path).writeAsStringSync('${encoder.convert(samples)}\n');
  }, skip: !autoUpdateGoldenFiles);
}

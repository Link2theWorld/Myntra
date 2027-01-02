import 'package:fl_clash/common/legacy_rules.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';

/// In which a name the app doesn't know itself stands for an exit.
LegacyRow legacyRow(int id, String line, {int? profileId, bool? customExit}) {
  final rule = Rule.parse(line, id: id);
  return (
    id: id,
    profileId: profileId,
    rule: rule.copyWith(
      profileId: profileId,
      customExit:
          customExit ?? !RuleTarget.ruleTargetNames.contains(rule.ruleTarget),
    ),
    line: line,
  );
}

LegacyProfile legacyProfile(
  int id, {
  Set<int> off = const {},
  Map<String, String> exits = const {},
  bool hasScript = false,
}) => (id: id, hasScript: hasScript, off: off, exits: exits);

LegacyRules legacyRules(
  List<LegacyRow> rows, [
  List<LegacyProfile> profiles = const [],
  Set<int> others = const {},
]) => LegacyRules(
  rows: rows,
  profiles: profiles,
  profileIds: {for (final profile in profiles) profile.id, ...others},
);

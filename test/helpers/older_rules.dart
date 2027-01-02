import 'package:drift/drift.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/models/models.dart';

OrderingTerm _byOrder($RulesTable row) =>
    OrderingTerm(expression: row.order, nulls: NullsOrder.last);

/// What older versions did with the rules they kept in the database.
extension OlderRules on RulesDao {
  Selectable<Rule> queryGlobalRules() =>
      (select(rules)
            ..where((row) => row.profileId.isNull())
            ..orderBy([_byOrder]))
          .map((row) => row.toRule());

  /// The profile's own rules come before the global ones it keeps.
  Selectable<Rule> queryAddedRules(int profileId) {
    final off = selectOnly(disabledRules)
      ..addColumns([disabledRules.ruleId])
      ..where(disabledRules.profileId.equals(profileId));
    final query = select(rules)
      ..where(
        (row) =>
            (row.profileId.isNull() | row.profileId.equals(profileId)) &
            row.id.isNotInQuery(off),
      )
      ..orderBy([(row) => OrderingTerm.asc(row.profileId.isNull()), _byOrder]);
    return query.map((row) => row.toRule());
  }

  Selectable<int> queryDisabledRuleIds(int profileId) => (select(
    disabledRules,
  )..where((row) => row.profileId.equals(profileId))).map((row) => row.ruleId);

  Future<int> putDisabled(int profileId, int ruleId) =>
      into(disabledRules).insertOnConflictUpdate(
        DisabledRule(profileId: profileId, ruleId: ruleId).toCompanion(),
      );
}

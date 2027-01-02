import 'package:drift/native.dart';
import 'package:fl_clash/database/database.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Database database;

  setUp(() async {
    database = Database(NativeDatabase.memory());
    await database.profilesDao.putAll([
      const Profile(id: 1, autoUpdateDuration: Duration.zero).toCompanion(),
    ]);
  });

  tearDown(() async {
    await database.close();
  });

  test('added rules follow profile then global UI order', () async {
    await database.rulesDao.putRule(
      const Rule(id: 4, content: 'global second', order: 'b'),
    );
    await database.rulesDao.putRule(
      const Rule(id: 2, content: 'profile second', order: 'b'),
      profileId: 1,
    );
    await database.rulesDao.putRule(
      const Rule(id: 3, content: 'global first', order: 'a'),
    );
    await database.rulesDao.putRule(
      const Rule(id: 1, content: 'profile first', order: 'a'),
      profileId: 1,
    );

    final rules = await database.rulesDao.queryAddedRules(1).get();

    expect(rules.map((rule) => rule.id), [1, 2, 3, 4]);
  });

  test('the rules of an older version are read one by one', () async {
    await database.profilesDao.putAll([
      const Profile(
        id: 2,
        autoUpdateDuration: Duration.zero,
        scriptId: 9,
        exitTargets: {'Games': 'Tokyo'},
      ).toCompanion(),
      const Profile(
        id: 3,
        type: ProfileType.custom,
        autoUpdateDuration: Duration.zero,
        scriptId: 9,
      ).toCompanion(),
    ]);
    for (final (rule, profileId) in [
      (const Rule(id: 14, content: 'last', ruleTarget: 'REJECT'), null),
      (
        const Rule(
          id: 13,
          content: 'global',
          ruleTarget: 'Games',
          customExit: true,
          order: 'a',
        ),
        null,
      ),
      (
        const Rule(
          id: 12,
          ruleAction: RuleAction.IP_CIDR,
          content: 'own',
          ruleTarget: 'REJECT',
          noResolve: true,
          order: 'b',
        ),
        2,
      ),
      (const Rule(id: 11, content: 'by hand', order: 'a'), 3),
    ]) {
      await database.rulesDao.putRule(rule, profileId: profileId);
    }
    await database.customStatement(
      'INSERT INTO rules (id, rule_action, content, rule_target, "order", '
      "profile_id) VALUES (20, 'FUTURE', 'x', 'REJECT', 'aa', NULL), "
      "(21, 'FUTURE', NULL, 'REJECT', 'a', 2), "
      "(22, 'FUTURE', 'by hand', 'REJECT', 'a', 3)",
    );
    await database.customStatement(
      "UPDATE profiles SET type = 'future', exit_targets = 'broken' "
      'WHERE id = 1',
    );
    await database.rulesDao.putDisabled(2, 13);

    final old = await database.rulesDao.legacyRules();

    expect(
      [for (final row in old.rows) (row.id, row.profileId, row.line)],
      [
        (21, 2, 'FUTURE,REJECT'),
        (12, 2, 'IP-CIDR,own,REJECT,no-resolve'),
        (13, null, 'DOMAIN,global,Games'),
        (20, null, 'FUTURE,x,REJECT'),
        (14, null, 'DOMAIN,last,REJECT'),
      ],
    );
    expect(
      [
        for (final row in old.rows)
          if (row.rule == null) row.id,
      ],
      [21, 20],
    );
    expect(old.rows[2].rule?.customExit, isTrue);
    expect(old.profileIds, {1, 2, 3});
    expect(old.profiles.map((profile) => profile.id), [1, 2]);
    expect(old.profiles.first.exits, isEmpty);
    expect(old.profiles.last, (
      id: 2,
      hasScript: true,
      off: old.profiles.last.off,
      exits: old.profiles.last.exits,
    ));
    expect(old.profiles.last.off, {13});
    expect(old.profiles.last.exits, {'Games': 'Tokyo'});
  });
}

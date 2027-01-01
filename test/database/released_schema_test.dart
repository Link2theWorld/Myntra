import 'package:drift/native.dart';
import 'package:fl_clash/database/database.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

/// The schema desktop 5.2.0 and Android 1.0.3 create, as SQLite recorded it.
const _releasedSchema = '''
CREATE TABLE "profiles" (
  "id" INTEGER NOT NULL,
  "type" TEXT NOT NULL,
  "label" TEXT NOT NULL,
  "current_group_name" TEXT NULL,
  "url" TEXT NOT NULL,
  "age_secret_key" TEXT NULL,
  "last_update_date" INTEGER NULL,
  "extend_type" TEXT NOT NULL,
  "script_id" INTEGER NULL,
  "match_target" TEXT NULL,
  "exit_targets" TEXT NULL,
  "auto_update_duration_millis" INTEGER NOT NULL,
  "subscription_info" TEXT NULL,
  "auto_update" INTEGER NOT NULL CHECK ("auto_update" IN (0, 1)),
  "selected_map" TEXT NOT NULL,
  "unfold_set" TEXT NOT NULL,
  "order" INTEGER NULL,
  "overrides" TEXT NULL,
  PRIMARY KEY ("id")
);
CREATE TABLE "scripts" (
  "id" INTEGER NOT NULL,
  "label" TEXT NOT NULL,
  "last_update_time" INTEGER NOT NULL,
  "url" TEXT NULL,
  "order" INTEGER NULL,
  PRIMARY KEY ("id")
);
CREATE TABLE "rules" (
  "id" INTEGER NOT NULL,
  "profile_id" INTEGER NULL REFERENCES profiles (id) ON DELETE CASCADE,
  "rule_action" TEXT NOT NULL,
  "content" TEXT NULL,
  "rule_target" TEXT NULL,
  "rule_provider" TEXT NULL,
  "sub_rule" TEXT NULL,
  "no_resolve" INTEGER NOT NULL DEFAULT 0 CHECK ("no_resolve" IN (0, 1)),
  "src" INTEGER NOT NULL DEFAULT 0 CHECK ("src" IN (0, 1)),
  "order" TEXT NULL,
  "custom_exit" INTEGER NOT NULL DEFAULT 0 CHECK ("custom_exit" IN (0, 1)),
  PRIMARY KEY ("id")
);
CREATE TABLE "disabled_rules" (
  "profile_id" INTEGER NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
  "rule_id" INTEGER NOT NULL REFERENCES rules (id) ON DELETE CASCADE,
  PRIMARY KEY ("profile_id", "rule_id")
);
CREATE TABLE "proxy_groups" (
  "id" INTEGER NOT NULL,
  "profile_id" INTEGER NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
  "name" TEXT NOT NULL,
  "type" TEXT NOT NULL,
  "proxies" TEXT NULL,
  "use" TEXT NULL,
  "definition" TEXT NOT NULL DEFAULT '{}',
  "order" TEXT NULL,
  PRIMARY KEY ("id")
);
CREATE TABLE "icon_records" (
  "url" TEXT NOT NULL,
  "last_accessed" INTEGER NOT NULL,
  PRIMARY KEY ("url")
);
CREATE TABLE "icon_sets" (
  "id" INTEGER NOT NULL,
  "name" TEXT NOT NULL,
  "url" TEXT NOT NULL,
  "icons" TEXT NOT NULL,
  "last_update_time" INTEGER NULL,
  "order" INTEGER NULL,
  PRIMARY KEY ("id")
);
CREATE TABLE "clash_providers" (
  "id" INTEGER NOT NULL,
  "kind" TEXT NOT NULL,
  "label" TEXT NOT NULL,
  "url" TEXT NOT NULL,
  "behavior" TEXT NULL,
  "format" TEXT NULL,
  "order" INTEGER NULL,
  PRIMARY KEY ("id")
);
CREATE TABLE "custom_proxies" (
  "id" INTEGER NOT NULL,
  "definition" TEXT NOT NULL,
  "order" TEXT NULL,
  "empty_options" TEXT NULL,
  PRIMARY KEY ("id")
);
CREATE TABLE "proxy_dialers" (
  "profile_id" INTEGER NOT NULL REFERENCES profiles (id) ON DELETE CASCADE,
  "proxy_id" INTEGER NOT NULL REFERENCES custom_proxies (id) ON DELETE CASCADE,
  "target" TEXT NOT NULL,
  PRIMARY KEY ("profile_id", "proxy_id")
);
CREATE TABLE "ip_qualities" (
  "ip" TEXT NOT NULL,
  "quality" TEXT NOT NULL,
  "checked_at" INTEGER NOT NULL,
  PRIMARY KEY ("ip")
);
CREATE TABLE "mitm_modules" (
  "id" INTEGER NOT NULL,
  "name" TEXT NOT NULL,
  "description" TEXT NOT NULL DEFAULT '',
  "url" TEXT NULL,
  "enabled" INTEGER NOT NULL DEFAULT 1 CHECK ("enabled" IN (0, 1)),
  "order" INTEGER NULL,
  "arguments" TEXT NOT NULL DEFAULT '{}',
  "resources" TEXT NOT NULL DEFAULT '{}',
  "system" TEXT NULL,
  "scripts" INTEGER NOT NULL DEFAULT 0,
  "asks_consent" INTEGER NOT NULL DEFAULT 0 CHECK ("asks_consent" IN (0, 1)),
  "accepted" INTEGER NULL CHECK ("accepted" IN (0, 1)),
  "last_update_time" INTEGER NOT NULL,
  PRIMARY KEY ("id")
);
CREATE INDEX idx_rule_target ON rules (rule_target);
CREATE INDEX idx_rules_profile_order ON rules (profile_id, "order");
CREATE INDEX idx_proxy_groups_profile_order ON proxy_groups (profile_id, "order");
CREATE INDEX last_accessed_url ON icon_records (last_accessed, url);
''';

const _releasedRows = '''
INSERT INTO scripts (id, label, last_update_time) VALUES (2, 'Script', 0);
INSERT INTO profiles (id, type, label, url, extend_type, script_id,
  auto_update_duration_millis, auto_update, selected_map, unfold_set)
  VALUES (1, 'url', 'Sub', 'https://example.com/sub', 'script', 2, 0, 1,
    '{"Select":"DIRECT"}', '[]');
INSERT INTO rules (id, profile_id, rule_action, content, rule_target)
  VALUES (3, 1, 'DOMAIN', 'a.example', 'DIRECT'),
    (4, NULL, 'DOMAIN', 'b.example', 'REJECT');
INSERT INTO disabled_rules (profile_id, rule_id) VALUES (1, 4);
INSERT INTO proxy_groups (id, profile_id, name, type)
  VALUES (5, 1, 'Select', 'Selector');
INSERT INTO clash_providers (id, kind, label, url)
  VALUES (6, 'rule', 'Rules', 'https://example.com/rules');
INSERT INTO custom_proxies (id, definition)
  VALUES (7, '{"name":"App","type":"ss"}');
INSERT INTO proxy_dialers (profile_id, proxy_id, target)
  VALUES (1, 7, 'DIRECT');
INSERT INTO mitm_modules (id, name, url, enabled, arguments, resources,
  scripts, asks_consent, accepted, last_update_time)
  VALUES (8, 'Module', 'https://example.com/module', 1, '{"a":"b"}',
    '{"c":"d"}', 2, 1, 1, 60),
    (9, 'Local', NULL, 0, '{}', '{}', 0, 0, NULL, 0);
''';

List<Map<String, Object?>> _dump(Database raw, String query) => [
  for (final row in raw.select(query)) Map.of(row),
];

List<Map<String, Object?>> _tables(Database raw) =>
    _dump(raw, 'SELECT type, name, sql FROM sqlite_master ORDER BY name');

List<Map<String, Object?>> _retired(Database raw) =>
    _dump(raw, 'SELECT * FROM mitm_modules ORDER BY id');

/// What a query built on the released table relies on.
Set<(Object?, Object?, Object?, Object?)> _columns(Database raw) => {
  for (final row in raw.select('PRAGMA table_info(mitm_modules)'))
    (row['name'], row['type'], row['notnull'], row['pk']),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Database raw;

  setUp(() => raw = sqlite3.openInMemory());

  tearDown(() => raw.close());

  Future<fl.Database> open() async {
    final database = fl.Database(
      NativeDatabase.opened(raw, closeUnderlyingOnClose: false),
    );
    addTearDown(database.close);
    await database.customSelect('SELECT 1').get();
    return database;
  }

  void seedRelease() {
    raw.execute(_releasedSchema);
    raw.execute(_releasedRows);
    raw.userVersion = 26;
  }

  test('a database of the last release opens with everything in it', () async {
    seedRelease();

    final database = await open();

    final profile = (await database.profilesDao.query().get()).single;
    expect(profile.label, 'Sub');
    expect(profile.url, 'https://example.com/sub');
    expect(profile.scriptId, 2);
    expect(profile.selectedMap, {'Select': 'DIRECT'});
    expect((await database.scriptsDao.query().get()).single.label, 'Script');
    expect(
      (await database.select(database.rules).get()).map((rule) => rule.content),
      ['a.example', 'b.example'],
    );
    expect(await database.select(database.disabledRules).get(), hasLength(1));
    expect(
      (await database.select(database.proxyGroups).get()).single.name,
      'Select',
    );
    expect(
      (await database.clashProvidersDao.query().get()).single.label,
      'Rules',
    );
    expect(await database.customProxiesDao.query().get(), hasLength(1));
    expect(await database.select(database.proxyDialers).get(), hasLength(1));
  });

  test('the retired modules stay as the last release left them, so it can '
      'open the database again', () async {
    seedRelease();
    final schema = _tables(raw);
    final modules = _retired(raw);

    final database = await open();
    await database.profilesDao.putAll([
      (await database.profilesDao.query().get()).single
          .copyWith(label: 'Renamed')
          .toCompanion(0),
    ]);
    await database.restore(
      const [],
      const [],
      const [],
      const [],
      const [],
      isOverride: true,
      hasDatabaseSnapshot: true,
    );

    expect(await database.profilesDao.query().get(), isEmpty);
    expect(_tables(raw), schema);
    expect(_retired(raw), modules);
    expect(raw.userVersion, 26);
  });

  test('a new database carries an empty table the last release can read and '
      'write', () async {
    await open();

    expect(raw.userVersion, 26);
    expect(_retired(raw), isEmpty);
    final columns = _columns(raw);
    raw.execute(
      'INSERT INTO mitm_modules (id, name, last_update_time) '
      "VALUES (1, 'Module', 0)",
    );
    final row = _retired(raw).single;

    final released = sqlite3.openInMemory();
    addTearDown(released.close);
    released.execute(_releasedSchema);
    released.execute(
      'INSERT INTO mitm_modules (id, name, last_update_time) '
      "VALUES (1, 'Module', 0)",
    );
    expect(columns, _columns(released));
    expect(row, _retired(released).single);
  });

  test('a database from before the modules gains the table as it '
      'upgrades', () async {
    seedRelease();
    raw.execute('DROP TABLE mitm_modules');
    raw.execute('DROP TABLE ip_qualities');
    raw.userVersion = 20;

    final database = await open();

    expect(raw.userVersion, 26);
    expect(_retired(raw), isEmpty);
    expect((await database.profilesDao.query().get()).single.label, 'Sub');
  });

  test('a 0.9.3 database keeps its modules and gains the columns later '
      'releases read', () async {
    seedRelease();
    raw.execute('ALTER TABLE mitm_modules DROP COLUMN accepted');
    raw.execute('ALTER TABLE mitm_modules DROP COLUMN asks_consent');
    raw.execute('ALTER TABLE rules DROP COLUMN custom_exit');
    raw.execute('ALTER TABLE profiles DROP COLUMN exit_targets');
    raw.userVersion = 23;
    final modules = _retired(raw);

    final database = await open();

    expect(raw.userVersion, 26);
    expect(
      _columns(raw).map((column) => column.$1),
      containsAll(['asks_consent', 'accepted']),
    );
    expect(_retired(raw), [
      for (final module in modules)
        {...module, 'asks_consent': 0, 'accepted': null},
    ]);
    expect((await database.profilesDao.query().get()).single.label, 'Sub');
    expect(
      (await database.select(database.rules).get()).map((rule) => rule.content),
      ['a.example', 'b.example'],
    );
  });
}

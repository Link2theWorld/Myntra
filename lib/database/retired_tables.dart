part of 'database.dart';

const _retiredModulesTable = 'mitm_modules';

/// Earlier releases on schema 26 query this table and run no migration, so it
/// stays until the schema version moves on.
extension RetiredTables on Database {
  Future<void> _keepRetiredTables() async {
    await customStatement('''
CREATE TABLE IF NOT EXISTS $_retiredModulesTable (
  id INTEGER NOT NULL PRIMARY KEY,
  name TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  url TEXT,
  enabled INTEGER NOT NULL DEFAULT 1,
  "order" INTEGER,
  arguments TEXT NOT NULL DEFAULT '{}',
  resources TEXT NOT NULL DEFAULT '{}',
  system TEXT,
  scripts INTEGER NOT NULL DEFAULT 0,
  asks_consent INTEGER NOT NULL DEFAULT 0,
  accepted INTEGER,
  last_update_time INTEGER NOT NULL
)''');
    final columns = await _columnsOf(_retiredModulesTable);
    for (final (name, type) in const [
      ('asks_consent', 'INTEGER NOT NULL DEFAULT 0'),
      ('accepted', 'INTEGER'),
    ]) {
      if (!columns.contains(name)) {
        await customStatement(
          'ALTER TABLE $_retiredModulesTable ADD COLUMN $name $type',
        );
      }
    }
  }
}

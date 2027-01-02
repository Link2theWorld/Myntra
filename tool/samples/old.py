"""A library as its first release left it, for the published app to bring up to date.

The steps back are read at run time from the migration test of the release whose
source is next to the driver, so none of its statements are repeated here.
"""

import os
import pathlib
import re
import sqlite3

import fake_server

STRING = r"'''(.*?)'''|'((?:[^'\\]|\\.)*)'|\"((?:[^\"\\]|\\.)*)\""


def _steps(text, version):
    """The statements of one step back, in order, those of the steps it starts with first."""
    body = re.search(rf'void _downgradeToV{version}\(Database raw\) \{{(.*?)\n\}}', text, re.S)[1]
    for call in re.finditer(
        r"_downgradeToV(\d+)\(raw\);|raw\.execute\(\s*((?:'''.*?'''|'(?:[^'\\]|\\.)*'|\"(?:[^\"\\]|\\.)*\"|\s)+),?\s*\);|(groupsSql\.replaceFirst)",
        body,
        re.S,
    ):
        if call[1]:
            yield from _steps(text, int(call[1]))
        elif call[3]:
            yield None
        else:
            parts = re.findall(STRING, call[2], re.S)
            yield ''.join(a or b or c for a, b, c in parts)


def _walk_back(database, text):
    groups = None
    for statement in _steps(text, 1):
        if statement is None:
            database.execute(groups.replace('"profile_id" INTEGER NOT NULL', '"profile_id" INTEGER NULL', 1))
            continue
        if statement == 'DROP TABLE proxy_groups':
            groups = database.execute(
                "SELECT sql FROM sqlite_master WHERE name = 'proxy_groups'"
            ).fetchone()[0]
        database.execute(statement)


def plant(data, state):
    """Replaces the library in [data], which an earlier run of the app left empty."""
    source = pathlib.Path(os.environ['SAMPLE_SOURCE'])
    text = (source / 'test/database/migration_v1_to_v2_test.dart').read_text('utf-8')
    path = data / 'database.sqlite'
    database = sqlite3.connect(path, isolation_level=None)
    for table in ('rules', 'scripts', 'profiles'):
        database.execute(f'DELETE FROM {table}')
    _walk_back(database, text)
    database.execute('PRAGMA foreign_keys = OFF')
    (data / 'profiles').mkdir(exist_ok=True)
    (data / 'scripts').mkdir(exist_ok=True)
    for number, (label, url) in enumerate(
        [('最早的订阅', f'{state.base}/sub/main'), ('Old file', '')], start=101
    ):
        row = {
            'id': number,
            'label': label,
            'url': url,
            'auto_update_duration_millis': 86400000,
            'auto_update': 1 if url else 0,
            'overwrite_type': 'standard',
            'selected_map': '{"PROXY": "Tokyo 01"}',
            'unfold_set': '["PROXY"]',
            'order': number,
        }
        known = {item[1] for item in database.execute('PRAGMA table_info(profiles)')}
        row = {key: value for key, value in row.items() if key in known}
        names = ', '.join(f'"{key}"' for key in row)
        marks = ', '.join('?' * len(row))
        database.execute(f'INSERT INTO profiles ({names}) VALUES ({marks})', [*row.values()])
        content = fake_server.profile(*state.ports)
        (data / 'profiles' / f'{number}.yaml').write_text(content, 'utf-8')
    database.execute(
        "INSERT INTO scripts (id, label, last_update_time) VALUES (201, '最早的脚本', 1700000000)"
    )
    (data / 'scripts' / '201.js').write_text(fake_server.SCRIPT, 'utf-8')
    for number, rule in enumerate(
        ['DOMAIN-SUFFIX,old.example.com,DIRECT', 'IP-CIDR,198.51.100.0/24,REJECT,no-resolve'],
        start=301,
    ):
        database.execute('INSERT INTO rules (id, value) VALUES (?, ?)', [number, rule])
    version = database.execute('PRAGMA user_version').fetchone()[0]
    database.close()
    if version != 1:
        raise SystemExit(f'the library went back to {version}, not 1')

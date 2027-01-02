"""Reads a data directory on its own terms: no code of the app is involved."""

import hashlib
import json
import pathlib
import shutil
import sqlite3
import tempfile
from xml.etree import ElementTree

CONCORD_ID = 'io.github.link2theworld.myntra.concord'


def _decoded(value):
    if isinstance(value, str) and value[:1] in '{[':
        try:
            return json.loads(value)
        except ValueError:
            return value
    return value


def _tables(path):
    """Opens a copy, as the first reader of a file with a log folds the log in."""
    with tempfile.TemporaryDirectory() as folder:
        for suffix in ('', '-wal', '-shm'):
            source = path.with_name(path.name + suffix)
            if source.exists():
                shutil.copyfile(source, pathlib.Path(folder) / source.name)
        database = sqlite3.connect(pathlib.Path(folder) / path.name)
        database.row_factory = sqlite3.Row
        names = [
            row['name']
            for row in database.execute(
                "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name"
            )
            if not row['name'].startswith('sqlite_')
        ]
        found = {
            'userVersion': database.execute('PRAGMA user_version').fetchone()[0],
            'integrity': database.execute('PRAGMA integrity_check').fetchone()[0],
            'tables': {},
        }
        for name in names:
            columns = [row['name'] for row in database.execute(f'PRAGMA table_info("{name}")')]
            rows = [
                {key: _decoded(row[key]) for key in columns}
                for row in database.execute(f'SELECT * FROM "{name}"')
            ]
            found['tables'][name] = {'columns': columns, 'rows': rows}
        database.close()
        return found


def _preferences(text):
    return {
        key.removeprefix('flutter.'): _decoded(value)
        for key, value in json.loads(text).items()
    }


def _files(home):
    listed = {}
    for path in sorted(home.rglob('*')):
        if path.is_symlink() or not path.is_file():
            continue
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        listed[path.relative_to(home).as_posix()] = {
            'bytes': path.stat().st_size,
            'sha256': digest,
        }
    return listed


def describe(home):
    home = pathlib.Path(home)
    found = {'files': _files(home)}
    for name in ('database.sqlite', 'usage.sqlite'):
        if (home / name).exists():
            found[name] = _tables(home / name)
    preferences = home / 'shared_preferences.json'
    if preferences.exists():
        found['preferences'] = _preferences(preferences.read_text('utf-8'))
    for name in ('picked-servers.json', 'mintyx_known_hosts.json'):
        if (home / name).exists():
            found[name] = json.loads((home / name).read_text('utf-8'))
    return found


def describe_android(root):
    """The same of an app's folder on Android, whose settings are XML."""
    library = next(root.rglob('database.sqlite'))
    found = {**describe(library.parent), 'files': _files(root)}
    found['library'] = library.parent.relative_to(root).as_posix()
    for path in root.glob('shared_prefs/*.xml'):
        values = {}
        for item in ElementTree.parse(path).getroot():
            text = item.text if item.tag == 'string' else item.get('value')
            values[item.get('name').removeprefix('flutter.')] = (
                _decoded(text) if item.tag == 'string' else json.loads(text)
            )
        found.setdefault('allPreferences', {})[path.name] = values
        if path.name == 'FlutterSharedPreferences.xml':
            found['preferences'] = values
    return found


class _Checks(list):
    def say(self, what, wanted, got):
        self.append({'what': what, 'wanted': wanted, 'got': got, 'ok': wanted == got})


def _within(wanted, got, path=''):
    """Every leaf of [wanted], beside what [got] has in its place."""
    if isinstance(wanted, dict) and path != 'patchClashConfig.hosts':
        for key, value in wanted.items():
            inner = got.get(key) if isinstance(got, dict) else None
            yield from _within(value, inner, f'{path}.{key}'.lstrip('.'))
    else:
        yield path, wanted, got


def check(plan, found, secrets=None):
    """What the plan asked for, against what the files hold."""
    checks = _Checks()
    tables = found['database.sqlite']['tables']
    rows = {name: table['rows'] for name, table in tables.items()}
    config = found['preferences'].get('config') or {}
    checks.say('database version', 26, found['database.sqlite']['userVersion'])
    checks.say('database is sound', 'ok', found['database.sqlite']['integrity'])
    checks.say('settings version', 1, found['preferences'].get('version'))
    app = config.get('appSettingProps', {})
    checks.say('disclaimer accepted', 1, app.get('acceptedDisclaimerVersion'))

    profiles = sorted(rows['profiles'], key=lambda row: (row['order'] is None, row['order']))
    wanted = ['主力订阅.yaml']
    if plan['kind'] != 'fresh':
        wanted += ['加密的订阅', '本地文件', 'Shared', '手动配置']
    checks.say('profiles in order', wanted, [row['label'] for row in profiles])
    for row in profiles:
        if row['type'] != 'custom':
            name = f'profiles/{row["id"]}.yaml'
            kept = any(path.endswith(name) for path in found['files'])
            checks.say(f'{row["label"]} has its file', True, kept)
    current = next((row for row in profiles if row['id'] == config.get('currentProfileId')), {})
    checks.say('profile in use', '主力订阅.yaml', current.get('label'))
    if plan['kind'] == 'fresh':
        return checks

    by_label = {row['label']: row for row in profiles}
    main = by_label.get('主力订阅.yaml', {})
    edit = plan['subscriptions'][0]['edit']
    checks.say('update interval', edit['autoUpdateDuration'] * 1000, main.get('auto_update_duration_millis'))
    checks.say('custom exits', edit['exitTargets'], main.get('exit_targets'))
    checks.say(
        'traffic told by the subscription',
        {'upload': 1073741824, 'download': 5368709120, 'total': 107374182400, 'expire': 1924992000},
        main.get('subscription_info'),
    )
    for path, want, got in _within(edit['overrides'], main.get('overrides') or {}):
        checks.say(f'override {path}', want, got)
    checks.say('a server is picked', True, bool(main.get('selected_map')))
    checks.say('groups are unfolded', True, bool(main.get('unfold_set')))
    checks.say('no automatic update', 0, by_label.get('加密的订阅', {}).get('auto_update'))
    checks.say('a profile with a script', True, by_label.get('本地文件', {}).get('script_id') is not None)

    checks.say('scripts', ['Remote script', '本地脚本'], sorted(row['label'] for row in rows['scripts']))
    rules = rows['rules']
    checks.say('global rules', len(plan['globalRules']), sum(row['profile_id'] is None for row in rules))
    skipped = plan.get('skippedRules', 1)
    checks.say('global rules a profile skips', skipped, len(rows['disabled_rules']))
    checks.say('rules with a custom exit', 1, sum(row['custom_exit'] for row in rules))
    custom = by_label.get('手动配置', {}).get('id')
    checks.say('rules of the custom profile', 3, sum(row['profile_id'] == custom for row in rules))
    checks.say('groups of the custom profile', 3, len(rows['proxy_groups']))
    checks.say('own servers', 2, len(rows['custom_proxies']))
    checks.say('a server behind another', 'Own front', (rows['proxy_dialers'] or [{}])[0].get('target'))
    checks.say('rule sets', ['Ads', 'CDN', '本地规则集'], sorted(row['label'] for row in rows['clash_providers']))
    checks.say('icon sets', 2, len(rows['icon_sets']))
    looked_up = sorted(item['ip'] for item in plan['ipQuality'])
    checks.say('addresses looked up', looked_up, sorted(row['ip'] for row in rows['ip_qualities']))

    settings = plan['settings']
    for name, value in settings.items():
        if name in ('hotKeyActions', 'excludeSSIDs'):
            continue
        for path, want, got in _within(value, config.get(name) or {}, name):
            checks.say(f'setting {path}', want, got)
    checks.say('mode', plan['mode'], config['patchClashConfig'].get('mode'))
    box = config.get('windowGeometry') or {}
    if 'window' in plan:
        keys = ('left', 'top', 'width', 'height')
        # macOS keeps no place, and fits the height to the screen.
        known = [0, 1, 2, 3] if plan['platform'] != 'macos' else [2]
        wanted = [plan['window'][index] for index in known]
        checks.say('window', wanted, [box.get(keys[index]) for index in known])
    checks.say('wireless names', settings['excludeSSIDs'], config.get('excludeSSIDs'))
    if 'hotKeyActions' in settings:
        checks.say('shortcuts', 12, len(config.get('hotKeyActions', [])))
    dav = config.get('davProps') or {}
    checks.say('online backup', plan['dav']['uri'], dav.get('uri'))
    checks.say('its password is masked', True, str(dav.get('password')).startswith('v1.'))

    saved = found['preferences']
    checks.say('servers with a quota', sorted(plan['quotas']), sorted(saved.get('server_quotas') or {}))
    checks.say('server exits', True, set(plan['nodeExits']) <= set(saved.get('node_exits') or {}))
    checks.say('bytes by server', True, set(plan['nodeUsage']) <= set(saved.get('node_usage') or {}))
    checks.say('skipped update', plan['skippedUpdate'], saved.get('skipped_update'))
    if 'oldUsage' in plan:
        usage = found['usage.sqlite']['tables']['usage_records']['rows']
        checks.say('usage of old days', True, any(row['hour'] == -1 for row in usage))
        checks.say('usage by the hour', True, any(row['hour'] >= 0 for row in usage))
    if plan['platform'] in ('windows', 'macos'):
        servers = [item['id'] for item in saved.get('panel_servers') or []]
        checks.say('paired servers', ['sample-direct', 'sample-ssh'], servers)
        kept = {item['account'] for item in secrets or []}
        checks.say('pairings in the store', True, {'sample-direct', 'sample-ssh'} <= kept)
    if secrets is not None:
        hidden = main.get('url') == 'secret://stored'
        kept = {item['account'] for item in secrets}
        checks.say('a hidden link is in the store', hidden, f'profile_{main.get("id")}' in kept)
    return checks

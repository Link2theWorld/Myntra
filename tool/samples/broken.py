"""Spoils a good sample, one way at a time.

    python3 broken.py <folder with the data> <name>
    python3 broken.py <backup.zip> backup-escapes
    python3 broken.py --list

A full disk is not a state of the data, so `full-disk` leaves it as it is and
full_disk.sh makes a place with no room to open it in.
"""

import argparse
import io
import json
import pathlib
import sqlite3
import zipfile


def _preferences(data):
    path = data / 'shared_preferences.json'
    return path, json.loads(path.read_text('utf-8'))


def _write_config(data, change):
    path, values = _preferences(data)
    config = json.loads(values['flutter.config'])
    change(config)
    values['flutter.config'] = json.dumps(config, ensure_ascii=False)
    path.write_text(json.dumps(values, ensure_ascii=False), 'utf-8')


def _library(data, *statements):
    """Left in the log, as the app leaves it."""
    database = sqlite3.connect(data / 'database.sqlite', isolation_level=None)
    database.execute('PRAGMA journal_mode = WAL')
    for statement in statements:
        database.execute(statement)
    if hasattr(database, 'setconfig'):
        database.setconfig(sqlite3.SQLITE_DBCONFIG_NO_CKPT_ON_CLOSE)
    database.close()


def _profile_in_use(data):
    config = json.loads(_preferences(data)[1]['flutter.config'])
    return data / 'profiles' / f'{config["currentProfileId"]}.yaml'


def settings_cut(data):
    """The settings stop half way, as after a write that never ended."""
    path, _ = _preferences(data)
    whole = path.read_bytes()
    path.write_bytes(whole[: len(whole) // 2])


def setting_wrong_type(data):
    """Two values have the wrong type, in two different groups of settings."""

    def change(config):
        config['appSettingProps']['delayTestTimeout'] = 'fast'
        config['networkProps']['bypassDomain'] = 'localhost'

    _write_config(data, change)


def rows_unreadable(data):
    """One rule has an unknown kind and one group of servers has no readable definition."""
    _library(
        data,
        "UPDATE rules SET rule_action = 'NO_SUCH_RULE' WHERE id = (SELECT min(id) FROM rules)",
        "UPDATE proxy_groups SET definition = '{\"icon\":' "
        'WHERE id = (SELECT min(id) FROM proxy_groups)',
    )


def subscription_half(data):
    """The file of the subscription in use stops half way."""
    path = _profile_in_use(data)
    whole = path.read_bytes()
    path.write_bytes(whole[: len(whole) // 2])


def subscription_gone(data):
    """The subscription in use has no file."""
    _profile_in_use(data).unlink()


def store_unreadable(data):
    """The system's store answers nothing, so links are known only to be there.

    The data stays as it is: open it with nothing in the store.
    """


def log_gone(data):
    """The library without its log: 4096 bytes that hold no table at all."""
    for suffix in ('-wal', '-shm'):
        (data / f'database.sqlite{suffix}').unlink(missing_ok=True)


def settings_newer(data):
    """Settings written by a later version than the last one there was."""
    path, values = _preferences(data)
    values['flutter.version'] = 2
    path.write_text(json.dumps(values, ensure_ascii=False), 'utf-8')


def library_newer(data):
    """A library of a later schema, with a column nobody knows."""
    _library(
        data,
        'ALTER TABLE profiles ADD COLUMN from_the_future TEXT NULL',
        'PRAGMA user_version = 27',
    )


def full_disk(data):
    """No room to write: the data stays as it is."""


def backup_escapes(backup):
    """A backup whose entries point out of the folder it is unpacked in."""
    out = io.BytesIO()
    with zipfile.ZipFile(io.BytesIO(backup)) as source, zipfile.ZipFile(out, 'w') as target:
        for item in source.infolist():
            target.writestr(item, source.read(item))
        for name in (
            '../escaped.txt',
            '/escaped-absolute.txt',
            'profiles/../../escaped-profile.yaml',
            'scripts/..\\..\\escaped-script.js',
            'C:\\escaped-drive.txt',
        ):
            target.writestr(name, 'escaped')
        link = zipfile.ZipInfo('profiles/link.yaml')
        link.create_system = 3
        link.external_attr = 0o120777 << 16
        target.writestr(link, '../../escaped-link.yaml')
    return out.getvalue()


WAYS = {
    way.__name__.replace('_', '-'): way
    for way in (
        settings_cut,
        setting_wrong_type,
        rows_unreadable,
        subscription_half,
        subscription_gone,
        log_gone,
        settings_newer,
        library_newer,
        full_disk,
        store_unreadable,
    )
}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('data', nargs='?', type=pathlib.Path)
    parser.add_argument('name', nargs='?', choices=[*WAYS, 'backup-escapes'])
    parser.add_argument('--list', action='store_true')
    options = parser.parse_args()
    if options.list or not options.name:
        for name, way in [*WAYS.items(), ('backup-escapes', backup_escapes)]:
            print(f'{name}: {way.__doc__.splitlines()[0]}')
    elif options.name == 'backup-escapes':
        options.data.write_bytes(backup_escapes(options.data.read_bytes()))
    else:
        WAYS[options.name](options.data)

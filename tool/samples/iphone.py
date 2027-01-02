"""The same samples from the iPhone app, on a simulator.

Nothing was ever published for iOS, so both apps come from the source of one tag:
one with the driver on top, and one without, which opens what the first one left.
A simulator has no packet tunnels, so nothing here ever connects.
"""

import argparse
import contextlib
import json
import pathlib
import plistlib
import shutil
import sys
import tarfile
import time

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import describe  # noqa: E402
import fake_server  # noqa: E402
import plan as plans  # noqa: E402
from make import BASE, HERE, read, run, version_of  # noqa: E402

BUNDLE = 'com.example.myntra'


def build(source, tag, work):
    """Both apps, side by side."""
    source = pathlib.Path(source).resolve()
    entry = source / 'tool' / 'samples'
    entry.mkdir(parents=True, exist_ok=True)
    for name in ('driver.dart', 'main_mobile.dart'):
        shutil.copy(HERE / name, entry / name)
    store = 'profile_store.dart' if version_of(tag) >= (4, 5, 0) else 'profile_store_none.dart'
    shutil.copy(HERE / store, entry / 'profile_store.dart')
    run('flutter', 'pub', 'get', cwd=source)
    apps = {}
    for name, target in (('driven', 'tool/samples/main_mobile.dart'), ('plain', 'lib/main.dart')):
        run(
            *('flutter', 'build', 'ios', '--simulator', '--debug', '-t', target),
            *('--dart-define=APP_ENV=stable', f'--dart-define=RELEASE_TAG={tag}'),
            cwd=source,
        )
        apps[name] = work / name / 'Runner.app'
        apps[name].parent.mkdir(parents=True)
        run('ditto', source / 'build/ios/iphonesimulator/Runner.app', apps[name])
    return apps


def simctl(*command, **options):
    return run('xcrun', 'simctl', *command, **options)


def boot():
    listed = simctl('list', 'devices', 'available', '-j', capture_output=True, text=True).stdout
    phones = [
        phone
        for runtime, found in sorted(json.loads(listed)['devices'].items())
        if 'iOS' in runtime
        for phone in found
        if phone['name'].startswith('iPhone')
    ]
    phone = phones[-1]
    simctl('boot', phone['udid'], check=False)
    simctl('bootstatus', phone['udid'], '-b')
    return phone


def places(phone):
    def ask(kind):
        command = ('get_app_container', phone['udid'], BUNDLE, kind)
        return simctl(*command, capture_output=True, text=True).stdout.strip()

    groups = dict(line.split('\t') for line in ask('groups').splitlines())
    return pathlib.Path(ask('data')), pathlib.Path(groups[f'group.{BUNDLE}'])


def gather(phone, home):
    """What the app keeps, in both of its folders, less caches."""
    shutil.rmtree(home, ignore_errors=True)
    data, group = places(phone)
    skip = shutil.ignore_patterns('Caches', 'tmp', 'SplashBoard', 'Saved Application State', '.com.apple*')
    shutil.copytree(data, home / 'app', ignore=skip, symlinks=True)
    shutil.copytree(group, home / 'group', ignore=skip, symlinks=True)


def look(home):
    library = next(home.rglob('database.sqlite'))
    found = {**describe.describe(library.parent), 'files': describe.list_files(home)}
    found['library'] = library.parent.relative_to(home).as_posix()
    settings = home / 'app/Library/Preferences' / f'{BUNDLE}.plist'
    values = plistlib.loads(settings.read_bytes())
    found['preferences'] = describe.preferences(values)
    state = home / 'group/Library/tunnel-state.json'
    if state.exists():
        found['tunnel-state.json'] = json.loads(state.read_text('utf-8'))
    return found


def sample(kind, folder, state, phone, apps):
    results = folder / 'results'
    results.mkdir(parents=True)
    state.out, state.renamed = results, False
    state.plan = plans.PLANS[kind](BASE, 'ios')
    simctl('uninstall', phone['udid'], BUNDLE, check=False)
    simctl('install', phone['udid'], apps['driven'])
    log = folder / 'driver-app.log'
    simctl('launch', f'--stdout={log}', f'--stderr={log}', phone['udid'], BUNDLE)
    deadline = time.time() + 600
    while time.time() < deadline and not (results / 'failed.json').exists():
        time.sleep(3)
        with contextlib.suppress(Exception):
            simctl('io', phone['udid'], 'screenshot', folder / 'driven.png', capture_output=True, timeout=30)
    time.sleep(10)
    simctl('terminate', phone['udid'], BUNDLE, check=False)
    # Over the other one, as an update from the App Store would be.
    simctl('install', phone['udid'], apps['plain'])
    simctl('launch', phone['udid'], BUNDLE)
    time.sleep(40)
    with contextlib.suppress(Exception):
        simctl('io', phone['udid'], 'screenshot', folder / 'screen.png', timeout=30)
    simctl('terminate', phone['udid'], BUNDLE, check=False)
    time.sleep(5)
    home = folder / 'home'
    gather(phone, home)
    found = look(home)
    (folder / 'contents.json').write_text(json.dumps(found, ensure_ascii=False, indent=1), 'utf-8')
    with tarfile.open(folder / 'data.tar.gz', 'w:gz') as archive:
        archive.add(home, arcname=BUNDLE)
    shutil.rmtree(home)
    checks = describe.check(state.plan, found)
    (folder / 'expected.json').write_text(json.dumps(checks, ensure_ascii=False, indent=1), 'utf-8')
    wrong = [item for item in checks if not item['ok']]
    for item in wrong:
        print('WRONG', json.dumps(item, ensure_ascii=False), flush=True)
    return {
        'kind': kind,
        'madeBy': [
            'the app built from the source of the tag, with the driver on top',
            'the same app without the driver, installed over it, opened and closed it',
        ],
        'os': f'{phone["name"]} simulator',
        'failedSteps': read(results / 'failed.json', ['the driver never finished']),
        'checks': {'all': len(checks), 'wrong': len(wrong)},
    }


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tag', required=True)
    parser.add_argument('--source', required=True)
    parser.add_argument('--out', required=True)
    parser.add_argument('--work', required=True)
    parser.add_argument('--kinds', default='used')
    options = parser.parse_args()
    place = pathlib.Path(options.work).resolve()
    built = build(options.source, options.tag, place)
    device = boot()
    serving = fake_server.start(place / 'idle', {}, BASE)
    for wanted in options.kinds.split(','):
        target = pathlib.Path(options.out).resolve() / options.tag / 'iphone' / wanted
        target.mkdir(parents=True)
        made = {**sample(wanted, target, serving, device, built), 'tag': options.tag}
        text = json.dumps(made, ensure_ascii=False, indent=1)
        (target / 'about.json').write_text(text, 'utf-8')
        print(text, flush=True)

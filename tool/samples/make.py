"""Makes samples of the data an old release leaves, on a throwaway machine.

`library` compiles that release's own Dart code with the driver on top, and
`samples` puts it into the published package for one run, then lets the package
as published open and close what came of it.
"""

import argparse
import base64
import contextlib
import hashlib
import json
import os
import pathlib
import platform
import re
import shutil
import signal
import subprocess
import sys
import tarfile
import time
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import broken  # noqa: E402
import describe  # noqa: E402
import fake_server  # noqa: E402
import old  # noqa: E402
import plan as plans  # noqa: E402

HERE = pathlib.Path(__file__).parent
RELEASES = 'https://github.com/Link2theWorld/Myntra/releases/download'
BASE = 'http://127.0.0.1:18080'
SERVICES = ('Myntra Concord panel', 'Myntra Concord profile')
OS = {'Linux': 'linux', 'Darwin': 'macos', 'Windows': 'windows'}[platform.system()]


def run(*command, check=True, **options):
    print('+', *command, flush=True)
    return subprocess.run([str(part) for part in command], check=check, **options)


def version_of(tag):
    return tuple(int(part) for part in re.search(r'(\d+)\.(\d+)\.(\d+)', tag).groups())


# The library


def build_library(source, tag, target, out):
    source = pathlib.Path(source).resolve()
    mobile = target.startswith('android')
    entry = source / 'tool' / 'samples'
    shutil.rmtree(entry, ignore_errors=True)
    entry.mkdir(parents=True)
    for name in ('driver.dart', 'main_mobile.dart' if mobile else 'main_desktop.dart'):
        shutil.copy(HERE / name, entry / name)
    hidden = not mobile and version_of(tag) >= (4, 5, 0)
    store = 'profile_store.dart' if hidden else 'profile_store_none.dart'
    shutil.copy(HERE / store, entry / 'profile_store.dart')
    defines = {'APP_ENV': 'stable', 'RELEASE_TAG': tag}
    pin = source / 'tool' / 'mintyx_pin.json'
    if pin.exists():
        pin = json.loads(pin.read_text())
        defines |= {
            'MINTYX_RELEASE_TAG': pin['tag'],
            'MINTYX_LINUX_AMD64_SHA256': pin['linux_amd64_sha256'],
            'MINTYX_LINUX_ARM64_SHA256': pin['linux_arm64_sha256'],
        }
    if not mobile:
        defines['CONCORD_RELEASE'] = 'true'
    encoded = ','.join(
        base64.b64encode(f'{key}={value}'.encode()).decode() for key, value in defines.items()
    )
    flutter = shutil.which('flutter') or 'flutter'
    run(flutter, 'pub', 'get', cwd=source)
    platform_name, engine, host = {
        'linux': ('linux-x64', 'linux-x64-release', ''),
        'windows': ('windows-x64', 'windows-x64-release', ''),
        'macos': ('darwin', 'darwin-x64-release', ''),
        'android-arm64': ('android-arm64', 'android-arm64-release', 'linux-x64'),
        'android-x64': ('android-x64', 'android-x64-release', 'linux-x64'),
    }[target]
    run(flutter, 'precache', '--android' if mobile else f'--{target}', cwd=source)
    shutil.rmtree(source / '.dart_tool' / 'flutter_build', ignore_errors=True)
    main = 'main_mobile.dart' if mobile else 'main_desktop.dart'
    run(
        *(flutter, 'assemble', '--output=build/samples'),
        *(f'-dTargetPlatform={platform_name}', '-dBuildMode=release'),
        *(f'-dTargetFile=tool/samples/{main}', f'--DartDefines={encoded}'),
        'kernel_snapshot_program',
        cwd=source,
    )
    dill = next((source / '.dart_tool' / 'flutter_build').glob('*/app.dill'))
    root = pathlib.Path(flutter).resolve().parent.parent
    tools = root / 'bin' / 'cache' / 'artifacts' / 'engine' / engine / host
    out = pathlib.Path(out).resolve()
    out.parent.mkdir(parents=True, exist_ok=True)
    if target == 'macos':
        run(
            *(tools / 'gen_snapshot_arm64', '--deterministic'),
            *('--snapshot_kind=app-aot-macho-dylib', f'--macho={out}'),
            *('--macho-min-os-version=12.0',),
            '--macho-rpath=@executable_path/Frameworks,@loader_path/Frameworks',
            '--macho-install-name=@rpath/App.framework/App',
            dill,
        )
    else:
        tool = tools / ('gen_snapshot.exe' if target == 'windows' else 'gen_snapshot')
        run(tool, '--deterministic', '--snapshot_kind=app-aot-elf', f'--elf={out}', '--strip', dill)
    print('library', out.stat().st_size, flush=True)


# The package


def download(tag, folder):
    version = '.'.join(map(str, version_of(tag)))
    name = f'Myntra-Concord-{version}-' + {
        'linux': 'linux-amd64.deb',
        'windows': 'windows-amd64-setup.exe',
        'macos': 'macos-arm64.dmg',
    }[OS]
    folder.mkdir(parents=True, exist_ok=True)
    sums = f'Myntra-Concord-{version}-SHA256SUMS'
    for item in (sums, name):
        if not (folder / item).exists():
            urllib.request.urlretrieve(f'{RELEASES}/{tag}/{item}', folder / item)
    digest = hashlib.sha256((folder / name).read_bytes()).hexdigest()
    listed = dict(
        reversed(line.split(maxsplit=1)) for line in (folder / sums).read_text().splitlines()
    )
    if listed[name] != digest:
        raise SystemExit(f'{name} is not what {sums} says')
    return folder / name, digest


class App:
    """The installed package, as published or with the driver's library in it."""

    def __init__(self, package, library, work):
        self.work = work
        home = pathlib.Path.home()
        if OS == 'linux':
            run('sudo', 'apt-get', 'install', '-y', '--allow-downgrades', package)
            self.root = pathlib.Path('/usr/libexec/myntra-concord')
            self.data = home / '.local/share' / describe.CONCORD_ID
            self.driven = work / 'driven'
            shutil.copytree(self.root, self.driven)
            shutil.copy(library, self.driven / 'lib/libapp.so')
            self.program = 'myntra-concord'
        elif OS == 'windows':
            run(package, '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-')
            self.root = pathlib.Path(os.environ['ProgramFiles']) / 'Myntra Concord'
            self.data = pathlib.Path(os.environ['APPDATA']) / describe.CONCORD_ID
            self.driven = work / 'driven'
            shutil.copytree(self.root, self.driven)
            shutil.copy(library, self.driven / 'data/app.so')
            self.program = 'Myntra Concord.exe'
        else:
            mount = work / 'mount'
            run('hdiutil', 'attach', '-nobrowse', '-readonly', '-mountpoint', mount, package)
            bundle = pathlib.Path('/Applications/Myntra Concord.app')
            shutil.rmtree(bundle, ignore_errors=True)
            run('ditto', mount / bundle.name, bundle)
            run('hdiutil', 'detach', mount)
            signature = run('codesign', '-dv', bundle, capture_output=True, text=True).stderr
            self.team = re.search(r'TeamIdentifier=(\w+)', signature)[1]
            driven = work / 'driven' / bundle.name
            run('ditto', bundle, driven)
            shutil.copy(library, driven / 'Contents/Frameworks/App.framework/Versions/A/App')
            sign(driven)
            # So that the app as published has no password to ask for.
            helper = bundle / 'Contents/MacOS/MyntraConcordHelper'
            run('sudo', helper, 'install', '--owner-uid', os.getuid(), check=False)
            self.root = bundle / 'Contents/MacOS'
            self.driven = driven / 'Contents/MacOS'
            self.data = home / 'Library/Application Support' / describe.CONCORD_ID
            self.program = 'Myntra Concord'

    def start(self, driven, log):
        folder = self.driven if driven else self.root
        environment = {**os.environ, 'FLCLASH_ACCEPT_DISCLAIMER': '1', 'LANG': 'en_US.UTF-8'}
        return subprocess.Popen(
            [str(folder / self.program)],
            cwd=folder,
            env=environment,
            stdout=log,
            stderr=subprocess.STDOUT,
        )

    def end(self, process, kill=False):
        if process.poll() is None:
            if kill:
                process.kill()
            elif OS == 'windows':
                run('powershell', '-NoProfile', '-File', HERE / 'end_session.ps1', str(process.pid), check=False)
            else:
                process.send_signal(signal.SIGTERM)
        try:
            process.wait(25)
        except subprocess.TimeoutExpired:
            print('had to be killed', flush=True)
            process.kill()
            process.wait(10)
        if OS == 'windows':
            run('taskkill', '/F', '/IM', 'concord.exe', check=False, capture_output=True)
        else:
            run('pkill', '-9', '-x', 'concord|osascript', check=False)
        time.sleep(1)


def sign(bundle):
    """Ad hoc, as a library swapped in breaks the seal the package came with."""
    inner = [*(bundle / 'Contents/Frameworks').iterdir()]
    inner += [
        path
        for path in (bundle / 'Contents/MacOS').iterdir()
        if path.is_file() and path.name != 'Myntra Concord'
    ]
    for path in inner:
        run('codesign', '--force', '--sign', '-', path)
    run('codesign', '--force', '--sign', '-', bundle)


def screenshot(path):
    with contextlib.suppress(Exception):
        if OS == 'linux':
            run('import', '-window', 'root', path, timeout=20)
        elif OS == 'macos':
            run('screencapture', '-x', path, timeout=20)
        else:
            run('powershell', '-NoProfile', '-File', HERE / 'screenshot.ps1', path, timeout=60)


# The samples


def pack(app, folder):
    with tarfile.open(folder / 'data.tar.gz', 'w:gz') as archive:
        archive.add(app.data, arcname=describe.CONCORD_ID)


def autostart():
    if OS == 'linux':
        folder = pathlib.Path.home() / '.config/autostart'
        return {path.name: path.read_text() for path in folder.glob('*.desktop')}
    if OS == 'windows':
        query = ['reg', 'query', r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run']
        return {'Run': subprocess.run(query, capture_output=True, text=True).stdout}
    return {}


def clean(app, secrets):
    shutil.rmtree(app.data, ignore_errors=True)
    for item in secrets:
        drop_secret(item)
    for path in (pathlib.Path.home() / '.config/autostart').glob('*.desktop'):
        path.unlink()


def drop_secret(item):
    service, account = item['service'], item['account']
    if OS == 'linux':
        run('secret-tool', 'clear', 'service', service, 'account', account, check=False)
    elif OS == 'macos':
        command = ['security', 'delete-generic-password', '-s', service, '-a', account]
        run(*command, check=False, capture_output=True)
    else:
        run('cmdkey', f'/delete:{service}/{account}', check=False, capture_output=True)


KEYCHAIN = 'samples.keychain-db'


def new_keychain():
    """One whose password is known, so a later reader can be let in by script."""
    run('security', 'delete-keychain', KEYCHAIN, check=False, capture_output=True)
    run('security', 'create-keychain', '-p', 'sample', KEYCHAIN)
    run('security', 'set-keychain-settings', KEYCHAIN)
    run('security', 'unlock-keychain', '-p', 'sample', KEYCHAIN)
    run('security', 'list-keychains', '-d', 'user', '-s', KEYCHAIN)
    run('security', 'default-keychain', '-s', KEYCHAIN)


def open_secret(item, team):
    """Lets the published app read what its re-signed twin put in the keychain."""
    drop_secret(item)
    names = ['-s', item['service'], '-a', item['account']]
    run('security', 'add-generic-password', *names, '-w', item['secret'], '-A', KEYCHAIN)
    partitions = f'apple-tool:,apple:,teamid:{team}'
    command = ['security', 'set-generic-password-partition-list', '-S', partitions]
    run(*command, *names, '-k', 'sample', KEYCHAIN, stdout=subprocess.DEVNULL)


def stored_secrets(app):
    """What the published app itself put in the store, on Linux."""
    rows = describe.describe(app.data)['database.sqlite']['tables']['profiles']['rows']
    found = []
    for row in rows:
        item = {'service': SERVICES[1], 'account': f'profile_{row["id"]}'}
        command = ['secret-tool', 'lookup', 'service', item['service'], 'account', item['account']]
        answer = subprocess.run(command, capture_output=True, text=True)
        if answer.returncode == 0:
            found.append({**item, 'secret': answer.stdout})
    return found


def sample(app, kind, folder, state):
    """One run of the driver, then one of the package as published."""
    kill = kind == 'killed'
    results = folder / 'results'
    results.mkdir(parents=True)
    about = {'kind': kind, 'madeBy': [], 'os': platform.platform()}
    secrets = []
    if kind == 'grown-1':
        with (folder / 'first-app.log').open('wb') as log:
            process = app.start(driven=False, log=log)
            time.sleep(15)
            app.end(process)
        old.plant(app.data, state)
        about['madeBy'].append('a script, which put a library of schema 1 in its place')
    elif kind != 'untouched':
        state.out = results
        state.plan = plans.PLANS[kind](BASE, OS)
        state.renamed = False
        with (folder / 'driver-app.log').open('wb') as log:
            process = app.start(driven=True, log=log)
            deadline = time.time() + 420
            while process.poll() is None and time.time() < deadline:
                time.sleep(1)
                if kill and (results / 'ready').exists():
                    app.end(process, kill=True)
            about['driverExit'] = process.poll()
            app.end(process)
        about['madeBy'].append('driver library from the same tag inside the published package')
        unfinished = ['the driver never finished']
        about['failedSteps'] = read(results / 'failed.json', [] if kill else unfinished)
        secrets = read(results / 'secrets.json', [])
        if OS == 'macos':
            for item in secrets:
                open_secret(item, app.team)
        if kind == 'grown-18':
            old.step_back(app.data, 18, {item['account']: item['secret'] for item in secrets})
            about['madeBy'].append('a script, which took the library back to schema 18')
    if kill:
        pack(app, folder)
        found = describe.describe(app.data)
        about['madeBy'].append('killed while connected, and packed as it lay')
        # Connecting by itself would close the machine to all but the tunnel.
        broken.write_config(app.data, lambda config: config['appSettingProps'].update(autoRun=False))
    with (folder / 'published-app.log').open('wb') as log:
        process = app.start(driven=False, log=log)
        time.sleep(25)
        about['publishedStillRunning'] = process.poll() is None
        screenshot(folder / 'screen.png')
        app.end(process)
    opened = 'the published package, unchanged, opened and closed '
    about['madeBy'].append(opened + ('a copy' if kill else 'it'))
    about['autostart'] = autostart()
    if kind.startswith('grown'):
        secrets = stored_secrets(app)
        (results / 'secrets.json').write_text(json.dumps(secrets), 'utf-8')
    if kill:
        after = describe.describe(app.data)
        (folder / 'after.json').write_text(json.dumps(after, ensure_ascii=False, indent=1), 'utf-8')
    else:
        found = describe.describe(app.data)
    (folder / 'contents.json').write_text(json.dumps(found, ensure_ascii=False, indent=1), 'utf-8')
    if kind in plans.PLANS:
        checks = describe.check(state.plan, found, secrets)
        (folder / 'expected.json').write_text(json.dumps(checks, ensure_ascii=False, indent=1), 'utf-8')
        wrong = [item for item in checks if not item['ok']]
        about['checks'] = {'all': len(checks), 'wrong': len(wrong)}
        for item in wrong:
            print('WRONG', json.dumps(item, ensure_ascii=False), flush=True)
    if not kill:
        pack(app, folder)
    (folder / 'about.json').write_text(json.dumps(about, ensure_ascii=False, indent=1), 'utf-8')
    print(json.dumps(about, ensure_ascii=False, indent=1), flush=True)
    return secrets


def spoil(app, good, folder):
    """Every broken sample, and what the published app makes of each."""
    folder.mkdir(parents=True)
    backup = (good / 'results' / 'backup.zip').read_bytes()
    (folder / 'backup-escapes.zip').write_bytes(broken.backup_escapes(backup))
    for name, way in broken.WAYS.items():
        place = folder / name
        place.mkdir()
        shutil.rmtree(app.data)
        with tarfile.open(good / 'data.tar.gz') as archive:
            archive.extractall(app.data.parent, filter='tar')
        # Connected to nothing by default, its home page would show no servers.
        broken.write_config(app.data, lambda config: config['patchClashConfig'].update(mode='rule'))
        way(app.data)
        if name != 'full-disk':
            pack(app, place)
        elif OS == 'linux':
            whole = app.data.with_name('whole')
            app.data.rename(whole)
            run('sudo', 'sh', HERE / 'full_disk.sh', whole, app.data)
        if name == 'store-unreadable' and OS == 'linux':
            with contextlib.suppress(subprocess.TimeoutExpired):
                run('gnome-keyring-daemon', '--replace', '--components=pkcs11', check=False, timeout=5)
        with (place / 'published-app.log').open('wb') as log:
            process = app.start(driven=False, log=log)
            time.sleep(20)
            about = {'what': way.__doc__.strip(), 'publishedStillRunning': process.poll() is None}
            screenshot(place / 'screen.png')
            app.end(process)
        try:
            found = describe.describe(app.data)
        except Exception as error:  # noqa: BLE001
            found = {'unreadable': repr(error)}
        (place / 'after.json').write_text(json.dumps(found, ensure_ascii=False, indent=1), 'utf-8')
        (place / 'about.json').write_text(json.dumps(about, ensure_ascii=False, indent=1), 'utf-8')
        print(name, about, flush=True)
        if name == 'full-disk' and OS == 'linux':
            run('sudo', 'umount', app.data)


def read(path, otherwise):
    return json.loads(path.read_text('utf-8')) if path.exists() else otherwise


def make_samples(tag, library, out, kinds):
    if OS == 'macos':
        new_keychain()
    out = pathlib.Path(out).resolve() / tag / OS
    work = pathlib.Path(os.environ.get('RUNNER_TEMP', '.')).resolve() / 'samples-work' / tag
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    package, digest = download(tag, work / 'package')
    app = App(package, library, work)
    state = fake_server.start(work / 'idle', {}, BASE)
    secrets = []
    for kind in kinds:
        folder = out / kind
        if kind == 'broken':
            spoil(app, out / 'used', folder)
            continue
        clean(app, secrets)
        secrets = sample(app, kind, folder, state)
        about = json.loads((folder / 'about.json').read_text('utf-8'))
        about |= {'tag': tag, 'package': package.name, 'packageSha256': digest}
        (folder / 'about.json').write_text(json.dumps(about, ensure_ascii=False, indent=1), 'utf-8')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    library = commands.add_parser('library')
    library.add_argument('--source', required=True)
    library.add_argument('--tag', required=True)
    library.add_argument('--target', required=True)
    library.add_argument('--out', required=True)
    samples = commands.add_parser('samples')
    samples.add_argument('--tag', required=True)
    samples.add_argument('--library', required=True)
    samples.add_argument('--out', required=True)
    samples.add_argument('--kinds', default='untouched,fresh,used')
    options = parser.parse_args()
    if options.command == 'library':
        build_library(options.source, options.tag, options.target, options.out)
    else:
        make_samples(options.tag, options.library, options.out, options.kinds.split(','))

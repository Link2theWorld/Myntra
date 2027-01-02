"""Updates an installed desktop app while it is connected, with a real installer.

    python upgrade.py --package <new installer> --old <built app> --new <built app> --name 5.2.0 --out <folder>

`--old` is the version to start from and `--new` the one the package holds, both
with the rig's commands in them. The old one goes where its installer puts it
and holds the same data, updates itself by its own code, and the app the package
brings is the one people get. `--new` only reads back what was kept.

On Linux an app without its Helper cannot update itself, so the package goes in
with apt between the app's exit and its next start, as the Helper would do it.
"""
import argparse
import hashlib
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time

import system
from app import App
from desk import PORT, Rig
from servers import ASKED, SUBSCRIPTIONS

TAG = 'concord-v5.2.1-pre.1'
IDENTITY = 'io.github.link2theworld.myntra.concord'
WINDOWS, MAC = sys.platform == 'win32', sys.platform == 'darwin'
HOME = pathlib.Path.home()
DATA = pathlib.Path(os.environ['APPDATA']) / IDENTITY if WINDOWS else (
    HOME / 'Library/Application Support' if MAC else HOME / '.local/share') / IDENTITY
INSTALLED = pathlib.Path(os.environ['ProgramFiles']) / 'Myntra Concord' if WINDOWS else (
    HOME / 'rig-applications' if MAC else pathlib.Path('/usr/libexec/myntra-concord'))
# Everything the driver adds is in the compiled Dart code.
CODE = 'data/app.so' if WINDOWS else 'lib/libapp.so'
RELAUNCHED = {
    # Turns down administrator prompts, as everywhere in the rig.
    'FLUTTER_TEST': '1',
    'FLCLASH_ACCEPT_DISCLAIMER': '1',
}


def run(*command, check=True):
    print('$', *command, flush=True)
    return subprocess.run([str(part) for part in command], check=check)


def install(package, old):
    """The old app where its own installer puts it, with the rig's commands."""
    if MAC:
        shutil.rmtree(INSTALLED, ignore_errors=True)
        INSTALLED.mkdir()
        run('ditto', next(old.glob('*.app')), INSTALLED / 'Myntra Concord.app')
        return
    if WINDOWS:
        run(package, '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', '/NOICONS')
        shutil.copy2(old / CODE, INSTALLED / CODE)
    else:
        run('sudo', '-n', 'dpkg', '-i', package.resolve())
        run('sudo', '-n', 'cp', old / CODE, INSTALLED / CODE)


def staged(package):
    """The new app as the updater lays it out before it quits."""
    folder = pathlib.Path(tempfile.mkdtemp(prefix='rig-staged-'))
    mount = folder / 'mount'
    run('hdiutil', 'attach', package, '-nobrowse', '-readonly', '-noautoopen', '-mountpoint', mount)
    try:
        run('ditto', next(mount.glob('*.app')), folder / 'Myntra Concord.app')
    finally:
        run('hdiutil', 'detach', mount, '-force')
    return folder / 'Myntra Concord.app'


def update(app, package):
    """Returns once the new app runs or is about to, and its process if it is ours."""
    if MAC:
        new = staged(package)
        for key, value in RELAUNCHED.items():
            run('launchctl', 'setenv', key, value)
        started = time.time()
        app.do('install_update', tag=TAG, path=str(new))
        app.wait_exit(60)
        return started, None
    if WINDOWS:
        digest = hashlib.sha256(package.read_bytes()).hexdigest()
        started = time.time()
        app.do('install_update', tag=TAG, path=str(package.resolve()), sha256=digest)
        app.wait_exit(60)
        return started, None
    started = time.time()
    app.do('quit_for_update')
    app.wait_exit(60)
    run('sudo', '-n', 'dpkg', '-i', package.resolve())
    return started, subprocess.Popen(
        [str(INSTALLED / 'myntra-concord')], env={**os.environ, **RELAUNCHED},
        stdout=app.log.open('ab'), stderr=subprocess.STDOUT)


def end_all():
    names = ['Myntra Concord', 'myntra-concord', 'concord']
    for name in names:
        if WINDOWS:
            subprocess.run(['taskkill', '/F', '/IM', f'{name}.exe'], capture_output=True)
        else:
            subprocess.run(['pkill', '-9', '-x', name[:15] if not MAC else name], capture_output=True)
    time.sleep(2)


def differences(before, after, where=''):
    """Where what was saved reads back as something else; new settings are fine."""
    if before is None or where == '.config.windowGeometry':
        return []
    if where == '.config.networkProps.pacScript':
        # The default of 5.2.0 ended in going direct, which the fix takes out.
        before = before.replace('; DIRECT"', '"')
    if isinstance(before, dict) and isinstance(after, dict):
        return [
            found for key in before
            for found in differences(before[key], after.get(key), f'{where}.{key}')]
    if isinstance(before, list) and isinstance(after, list) and len(before) == len(after):
        return [found for index, pair in enumerate(zip(before, after))
                for found in differences(*pair, f'{where}[{index}]')]
    return [] if before == after else [f'{where}: {before!r} -> {after!r}']


def walk(rig, options, out):
    end_all()
    shutil.rmtree(DATA, ignore_errors=True)
    old = pathlib.Path(options.old)
    install(pathlib.Path(options.old_package) if options.old_package else pathlib.Path(options.package), old)
    rig.network.contents = {name: rig.network.profile(name) for name in ('A', 'B')}
    log = out / f'{options.name}.log'
    app = rig.app = App(INSTALLED, DATA, log, rig.patient)
    app.start()
    app.do('accept_disclaimer')
    ids = {name: app.do('add_subscription', url=rig.network.url(name), name=name) for name in ('A', 'B')}
    app.do('use_subscription', id=ids['B'])
    app.do('set_port', port=PORT)
    app.do('set_system_proxy', on=True)
    app.do('set_live', what='lan', on=True)
    time.sleep(5)
    app.do('press_connect')
    if not app.wait_for(lambda state: state['connected'], 30) or not rig.settled(20):
        raise RuntimeError(f'the old version did not connect: {app.state()}')
    time.sleep(3)
    before = app.do('data')
    rig.mark()
    started, process = update(app, pathlib.Path(options.package))
    exited = time.time()
    app.stop_watching()
    back = rig.settled(180)
    time.sleep(10)
    end = time.time()
    hits = rig.ledger.between(started, end)
    direct = [hit.at for hit in hits if hit.route == 'direct']
    through = [hit.at for hit in hits if hit.route != 'direct']
    after_exit = [at for at in through if at > exited]
    found = {
        'from': options.name, 'exited': round(exited - started, 1), 'came_back': back,
        'back_after': round(after_exit[0] - started, 1) if after_exit else None,
        'direct': len(direct),
        'first': round(direct[0] - started, 2) if direct else None,
        'last': round(direct[-1] - started, 2) if direct else None,
        'routes_after': sorted({hit.route for hit in hits if hit.at > end - 5}),
        'proxy': [[round(at - started, 2), on, detail] for at, on, detail in rig.watch.between(started, end)],
    }
    end_all()
    if process:
        process.wait(10)
    reader = rig.app = App(options.new, DATA, log)
    reader.start()
    after = reader.do('data')
    found['changed'] = differences(before, after)
    found['connects_again'] = reader.wait_for(lambda state: state['connected'], 30)
    rig.mark()
    reader.do('disconnect')
    found['open_after_disconnect'] = rig.each_asker(direct=True, quiet=1, seconds=10)
    reader.close()
    end_all()
    found['passes'] = back and found['routes_after'] == ['via-B'] and not found['changed'] and (
        found['open_after_disconnect']) and (options.leaks_known or not direct)
    return found


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--package', required=True)
    parser.add_argument('--old-package', help='the installer of the old version, when it is another')
    parser.add_argument('--old', required=True)
    parser.add_argument('--new', required=True)
    parser.add_argument('--name', required=True)
    parser.add_argument('--out', required=True)
    parser.add_argument('--leaks-known', action='store_true', help='the old version lets go as it quits')
    options = parser.parse_args()
    if os.environ.get('RUNNER_ENVIRONMENT') != 'github-hosted':
        sys.exit('It installs the app: a GitHub runner only.')
    out = pathlib.Path(options.out)
    out.mkdir(parents=True, exist_ok=True)
    system.write_hosts([ASKED, SUBSCRIPTIONS])
    # 5.2.0 on Linux sets no proxy without it; the new version gets none.
    rig = Rig(options.old, out, options.leaks_known)
    if not rig.each_asker(direct=True, quiet=1, seconds=60):
        sys.exit('The recorder does not hear the askers with no proxy set.')
    try:
        found = walk(rig, options, out)
    finally:
        rig.clear_proxy()
        for asker in rig.askers:
            asker.close()
        rig.watch.close()
        end_all()
    print(json.dumps(found, ensure_ascii=False), flush=True)
    (out / f'upgrade-{options.name}.json').write_text(json.dumps(found, ensure_ascii=False, indent=1))
    sys.exit(0 if found['passes'] else 1)


if __name__ == '__main__':
    main()

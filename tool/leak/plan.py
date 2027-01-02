"""Turns `run.json` into the matrices of `.github/workflows/leak.yaml`.

An app is built once for each version and driver; later runs take it from the
artifacts of the run that built it.
"""
import hashlib
import json
import os
import pathlib
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
VERSIONS = {'released': 'concord-v5.2.0', 'dev': 'a55377543acde36e3d48ef8a6eca89181fa1c2dc'}
PHONE_VERSIONS = {'released': 'android-v1.0.3', 'dev': 'a55377543acde36e3d48ef8a6eca89181fa1c2dc'}
SYSTEMS = {'linux': 'ubuntu-24.04', 'windows': 'windows-2022', 'macos': 'macos-26', 'android': 'ubuntu-24.04'}
ASSETS = {
    'linux': 'Myntra-Concord-5.2.0-linux-amd64.deb', 'windows': 'Myntra-Concord-5.2.0-windows-amd64-setup.exe',
    'macos': 'Myntra-Concord-5.2.0-macos-arm64.dmg'}


def exists(name):
    request = urllib.request.Request(
        f"https://api.github.com/repos/{os.environ['GITHUB_REPOSITORY']}/actions/artifacts?name={name}",
        headers={'Authorization': f"Bearer {os.environ['GH_TOKEN']}"})
    with urllib.request.urlopen(request) as answer:
        return any(not item['expired'] for item in json.load(answer)['artifacts'])


def hashed(*names):
    return hashlib.sha256(b''.join((HERE / name).read_bytes() for name in names)).hexdigest()[:10]


def main():
    wanted = json.loads((HERE / 'run.json').read_text())
    builds, runs, packages, upgrades = {}, {}, {}, {}
    for system, versions in wanted['systems'].items():
        phone = system == 'android'
        inputs = ['driver.dart', 'main_phone.dart', 'build_phone.sh', 'hooks.py'] if phone else [
            'driver.dart', 'main_concord.dart', 'build.py']
        digest = hashed(*inputs)
        for version in versions:
            ref = (PHONE_VERSIONS if phone else VERSIONS).get(version)
            pinned = version if ref else None
            if not ref:
                ref = wanted['refs'][version]['phone' if phone else 'desktop']
            entry = {
                'system': system, 'runner': SYSTEMS[system], 'version': version, 'ref': ref,
                'app': f'leak-app-{system}-{pinned or ref[:9]}-{digest}',
                # 5.2.0 gets nowhere on Linux without patient_wait.c, and only a fixed app has to pass.
                'flags': '--patient' if version in VERSIONS else '--gate',
                'only': wanted['only'].get(f'{system} {version}', '')}
            kind = 'macos' if system == 'macos' else 'android' if phone else 'desktop'
            runs.setdefault(kind, []).extend(
                [{**entry, 'walk': walk, 'old': f'leak-app-android-released-{digest}' if walk == 'upgrade' else ''}
                 for walk in wanted['phone_walks']] if phone else [entry])
            if not exists(entry['app']):
                builds.setdefault(kind, []).append(entry)
    for system in wanted['upgrades']:
        kind = 'macos' if system == 'macos' else 'desktop'
        ref = wanted['refs']['fixed']['desktop']
        digest = hashed('driver.dart', 'main_concord.dart', 'build.py')
        entry = {
            'system': system, 'runner': SYSTEMS[system], 'ref': ref, 'asset': ASSETS[system],
            'package': f'leak-package-{system}-{ref[:9]}',
            'old': f'leak-app-{system}-released-{digest}', 'new': f'leak-app-{system}-{ref[:9]}-{digest}'}
        upgrades.setdefault(kind, []).append(entry)
        if not exists(entry['package']):
            packages.setdefault(kind, []).append(entry)
    with open(os.environ['GITHUB_OUTPUT'], 'a') as out:
        for kind in ('desktop', 'macos', 'android'):
            out.write(f'build_{kind}={json.dumps(builds.get(kind, []))}\n')
            out.write(f'run_{kind}={json.dumps(runs.get(kind, []) if wanted["walk"] else [])}\n')
            out.write(f'package_{kind}={json.dumps(packages.get(kind, []))}\n')
            out.write(f'upgrade_{kind}={json.dumps(upgrades.get(kind, []))}\n')
        out.write(f"idle={wanted.get('idle_minutes', 45)}\n")


if __name__ == '__main__':
    main()

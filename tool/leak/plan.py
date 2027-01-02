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
SYSTEMS = {'linux': 'ubuntu-24.04', 'windows': 'windows-2022', 'macos': 'macos-latest', 'android': 'ubuntu-24.04'}


def exists(name):
    request = urllib.request.Request(
        f"https://api.github.com/repos/{os.environ['GITHUB_REPOSITORY']}/actions/artifacts?name={name}",
        headers={'Authorization': f"Bearer {os.environ['GH_TOKEN']}"})
    with urllib.request.urlopen(request) as answer:
        return any(not item['expired'] for item in json.load(answer)['artifacts'])


def main():
    wanted = json.loads((HERE / 'run.json').read_text())
    builds, runs = {}, {}
    for system in wanted['systems']:
        phone = system == 'android'
        inputs = ['driver.dart', 'main_phone.dart', 'build_phone.sh'] if phone else [
            'driver.dart', 'main_concord.dart', 'build.py']
        digest = hashlib.sha256(b''.join((HERE / name).read_bytes() for name in inputs)).hexdigest()[:10]
        for version in wanted['versions']:
            ref = (PHONE_VERSIONS if phone else VERSIONS).get(version)
            pinned = version if ref else None
            if not ref:
                ref = wanted['refs'][version]['phone' if phone else 'desktop']
            entry = {
                'system': system, 'runner': SYSTEMS[system], 'version': version, 'ref': ref,
                'app': f'leak-app-{system}-{pinned or ref[:9]}-{digest}'}
            kind = 'macos' if system == 'macos' else 'android' if phone else 'desktop'
            runs.setdefault(kind, []).append(entry)
            if not exists(entry['app']):
                builds.setdefault(kind, []).append(entry)
    with open(os.environ['GITHUB_OUTPUT'], 'a') as out:
        for kind in ('desktop', 'macos', 'android'):
            out.write(f'build_{kind}={json.dumps(builds.get(kind, []))}\n')
            out.write(f'run_{kind}={json.dumps(runs.get(kind, []))}\n')
        out.write(f"only={wanted.get('only', '')}\n")
        out.write(f"idle={wanted.get('idle_minutes', 45)}\n")
        out.write(f"restarts={wanted.get('restarts', 6)}\n")
        out.write(f"patient={'--patient' if wanted.get('patient', True) else ''}\n")
        out.write(f"gate={'--gate' if wanted.get('gate') else ''}\n")


if __name__ == '__main__':
    main()

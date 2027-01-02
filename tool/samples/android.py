"""The same samples from the Android release, on an emulator whose data can be read.

Only an arm64 package was ever published, and an emulator on a PC may not know
every instruction in it. `--package` takes one built from the source of the same
tag for the emulator's own processor instead.
"""

import argparse
import contextlib
import hashlib
import json
import os
import pathlib
import shutil
import sys
import tarfile
import time
import urllib.parse
import urllib.request
import zipfile

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import describe  # noqa: E402
import fake_server  # noqa: E402
import plan as plans  # noqa: E402
from make import BASE, RELEASES, read, run, version_of  # noqa: E402

PACKAGE = 'io.github.link2theworld.myntra'
REMOTE = '/data/local/tmp/sample.tar'


def adb(*command, **options):
    return run('adb', *command, **options)


def shell(command, **options):
    return adb('shell', command, **options)


def answer(command):
    return shell(command, capture_output=True, text=True, check=False).stdout.strip()


def download(tag, folder):
    version = '.'.join(map(str, version_of(tag)))
    name = f'Myntra-{version}-android-arm64.apk'
    sums = f'Myntra-Android-{version}-SHA256SUMS'
    folder.mkdir(parents=True, exist_ok=True)
    for item in (sums, name):
        urllib.request.urlretrieve(f'{RELEASES}/{tag}/{item}', folder / item)
    digest = hashlib.sha256((folder / name).read_bytes()).hexdigest()
    if digest not in (folder / sums).read_text():
        raise SystemExit(f'{name} is not what {sums} says')
    return folder / name, digest


def swap(package, library, out, abi):
    """The published package with the driver's library, signed by a key made here."""
    tools = sorted(pathlib.Path(os.environ['ANDROID_HOME'], 'build-tools').iterdir())[-1]
    loose = out.with_suffix('.loose')
    with zipfile.ZipFile(package) as source, zipfile.ZipFile(loose, 'w') as target:
        for item in source.infolist():
            if item.filename.startswith('META-INF/') and item.filename.endswith(
                ('.SF', '.RSA', '.EC', '.DSA', 'MANIFEST.MF')
            ):
                continue
            ours = item.filename == f'lib/{abi}/libapp.so'
            data = library.read_bytes() if ours else source.read(item)
            target.writestr(item.filename, data, compress_type=item.compress_type)
    run(tools / 'zipalign', '-f', '-P', '16', '4', loose, out)
    key = out.with_name('throwaway.jks')
    if not key.exists():
        run(
            *('keytool', '-genkeypair', '-keystore', key, '-storepass', 'sample-key'),
            *('-alias', 'sample', '-keyalg', 'RSA', '-dname', 'CN=sample'),
            stdout=-3,
        )
    run(tools / 'apksigner', 'sign', '--ks', key, '--ks-pass', 'pass:sample-key', out)


def install(package, abi):
    adb('uninstall', PACKAGE, check=False, capture_output=True)
    adb('install', '--abi', abi, '-g', package)
    shell(f'appops set {PACKAGE} ACTIVATE_VPN allow')


def launch():
    shell(f'am start -W -n {PACKAGE}/com.follow.clash.MainActivity', check=False)


def running():
    return bool(answer(f'pidof {PACKAGE}'))


def screenshot(path):
    with contextlib.suppress(Exception), path.open('wb') as image:
        adb('exec-out', 'screencap', '-p', stdout=image, timeout=30)


def pull(folder):
    """Everything the app keeps, less caches and its libraries."""
    shell(f'cd /data/data && tar -cf {REMOTE} {PACKAGE}')
    adb('pull', REMOTE, folder / 'data.tar', stdout=-3)
    home = folder / 'home'
    shutil.rmtree(home, ignore_errors=True)
    with tarfile.open(folder / 'data.tar') as archive:
        archive.extractall(home, filter='tar')
    root = home / PACKAGE
    for name in ('cache', 'code_cache', 'lib'):
        path = root / name
        path.unlink() if path.is_symlink() else shutil.rmtree(path, ignore_errors=True)
    return root


def put_back(folder):
    """Under the user the newly installed package was given."""
    owner = answer(f'stat -c %u /data/data/{PACKAGE}')
    adb('push', folder / 'data.tar', REMOTE, stdout=-3)
    shell(f'cd /data/data && tar -xf {REMOTE}')
    shell(f'chown -R {owner}:{owner} /data/data/{PACKAGE} && restorecon -R /data/data/{PACKAGE}')


def visit(site):
    """With netcat, as images with a readable data partition have no curl."""
    url = urllib.parse.urlsplit(site)
    ask = f'GET {url.path} HTTP/1.1\\r\\nHost: {url.hostname}\\r\\nConnection: close\\r\\n\\r\\n'
    command = f'printf "{ask}" | nc -w 10 -q 10 {url.hostname} 80 | wc -c'
    done = shell(command, check=False, capture_output=True, text=True)
    return f'{done.stdout} {done.stderr}'.strip()


def sample(kind, folder, state, driven, published, abi):
    results = folder / 'results'
    results.mkdir(parents=True)
    state.out, state.renamed, state.visit = results, False, visit
    state.plan = plans.PLANS[kind](BASE, 'android')
    install(driven, abi)
    for port in (18080, *state.ports):
        adb('reverse', f'tcp:{port}', f'tcp:{port}')
    adb('logcat', '-c', check=False)
    launch()
    deadline = time.time() + 480
    time.sleep(10)
    while time.time() < deadline and not (results / 'failed.json').exists():
        if not running():
            print('the app is gone', flush=True)
            break
        time.sleep(3)
        if time.time() > deadline - 400 and not (folder / 'driven.png').exists():
            screenshot(folder / 'driven.png')
    time.sleep(8)
    with (folder / 'driver-app.log').open('wb') as log:
        adb('logcat', '-d', '-v', 'brief', 'flutter:V', 'AndroidRuntime:E', 'libc:F', 'DEBUG:F', '*:S', stdout=log)
    shell(f'am force-stop {PACKAGE}')
    pull(folder)
    install(published, abi)
    put_back(folder)
    launch()
    time.sleep(30)
    still = running()
    screenshot(folder / 'screen.png')
    shell('input keyevent KEYCODE_HOME')
    time.sleep(3)
    shell(f'am force-stop {PACKAGE}')
    root = pull(folder)
    (folder / 'data.tar').unlink()
    with tarfile.open(folder / 'data.tar.gz', 'w:gz') as archive:
        archive.add(root, arcname=PACKAGE)
    found = describe.describe_android(root)
    (folder / 'contents.json').write_text(json.dumps(found, ensure_ascii=False, indent=1), 'utf-8')
    checks = describe.check(state.plan, found)
    (folder / 'expected.json').write_text(json.dumps(checks, ensure_ascii=False, indent=1), 'utf-8')
    wrong = [item for item in checks if not item['ok']]
    for item in wrong:
        print('WRONG', json.dumps(item, ensure_ascii=False), flush=True)
    shutil.rmtree(folder / 'home')
    return {
        'kind': kind,
        'os': f'Android {answer("getprop ro.build.version.release")}, {answer("getprop ro.product.cpu.abilist")}',
        'failedSteps': read(results / 'failed.json', ['the driver never finished']),
        'publishedStillRunning': still,
        'checks': {'all': len(checks), 'wrong': len(wrong)},
    }


def make_samples(tag, library, out, kinds, package=None):
    out = pathlib.Path(out).resolve() / tag / 'android'
    work = pathlib.Path(os.environ['RUNNER_TEMP'], 'samples-work', tag)
    if package:
        # Signed like the other one, as Android takes nothing unsigned.
        abi, published, digest = 'x86_64', pathlib.Path(package), None
        name = 'a package built from the source of the tag'
    else:
        abi, (published, digest) = 'arm64-v8a', download(tag, work)
        name = 'the published package'
    work.mkdir(parents=True, exist_ok=True)
    driven = work / 'driven.apk'
    swap(published, pathlib.Path(library), driven, abi)
    adb('root')
    time.sleep(3)
    adb('wait-for-device')
    state = fake_server.start(work / 'idle', {}, BASE)
    for kind in kinds:
        folder = out / kind
        folder.mkdir(parents=True)
        about = sample(kind, folder, state, driven, published, abi)
        about |= {'tag': tag, 'package': published.name, 'packageSha256': digest}
        about['madeBy'] = [
            f'driver library from the same tag inside {name}, signed anew',
            f'{name}, unchanged, opened and closed it',
        ]
        text = json.dumps(about, ensure_ascii=False, indent=1)
        (folder / 'about.json').write_text(text, 'utf-8')
        print(text, flush=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--tag', required=True)
    parser.add_argument('--package')
    parser.add_argument('--library', required=True)
    parser.add_argument('--out', required=True)
    parser.add_argument('--kinds', default='fresh,used')
    options = parser.parse_args()
    make_samples(options.tag, options.library, options.out, options.kinds.split(','), options.package)

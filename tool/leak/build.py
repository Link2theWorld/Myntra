"""Builds a desktop release with the rig's commands in it.

    python build.py <checkout to build> --out <folder>

Everything but the entry point is what a release has. The Core is the one the
checkout pins, or the one the last Concord release shipped; the Helper always
comes from that release, as the rig never installs it.
"""
import argparse
import json
import os
import pathlib
import re
import shutil
import subprocess
import sys

RELEASE = '5.2.0'
ASSETS = {
    'linux': f'Myntra-Concord-{RELEASE}-linux-amd64.deb',
    'darwin': f'Myntra-Concord-{RELEASE}-macos-arm64.dmg',
    'win32': f'Myntra-Concord-{RELEASE}-windows-amd64-setup.exe',
}
URL = f'https://github.com/Link2theWorld/Myntra/releases/download/concord-v{RELEASE}'
WINDOWS = sys.platform == 'win32'


def run(*command, **options):
    print('$', *command, flush=True)
    # `flutter` and `dart` are batch files on Windows.
    subprocess.run(command, check=True, shell=WINDOWS, **options)


def released(work):
    """The Core and the Helper out of the package people installed."""
    package = work / ASSETS[sys.platform]
    run('curl', '--fail', '--silent', '--show-error', '--location', '--output', str(package), f'{URL}/{package.name}')
    suffix = '.exe' if WINDOWS else ''
    if sys.platform == 'linux':
        run('dpkg-deb', '-x', str(package), str(work / 'deb'))
        folder = work / 'deb/usr/libexec/myntra-concord'
    elif sys.platform == 'darwin':
        mount = work / 'dmg'
        run('hdiutil', 'attach', '-nobrowse', '-readonly', '-mountpoint', str(mount), str(package))
        folder = next(mount.glob('*.app')) / 'Contents/MacOS'
    else:
        folder = work / 'installed'
        subprocess.run(
            [str(package), '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', '/NOICONS', f'/DIR={folder}'],
            check=True)
    kept = work / 'released'
    kept.mkdir()
    for name in ('concord', 'MyntraConcordHelper'):
        shutil.copy2(folder / f'{name}{suffix}', kept / f'{name}{suffix}')
    return kept / f'concord{suffix}', kept / f'MyntraConcordHelper{suffix}'


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('checkout')
    parser.add_argument('--out', required=True)
    options = parser.parse_args()
    root = pathlib.Path(options.checkout).resolve()
    out = pathlib.Path(options.out).resolve()
    work = root / 'build/leak'
    work.mkdir(parents=True)
    core, helper = released(work)
    if (root / 'tool/mynthe_pin.json').exists():
        run('dart', 'tool/mynthe.dart', cwd=root)
        core = next(path for path in (root / 'build/mynthe').glob('*/mynthe*') if path.stem == 'mynthe')

    pin = json.loads((root / 'tool/mintyx_pin.json').read_text())
    (root / 'env.json').write_text(json.dumps({
        'APP_ENV': 'stable', 'RELEASE_TAG': f'concord-v{RELEASE}', 'MINTYX_RELEASE_TAG': pin['tag'],
        'MINTYX_LINUX_AMD64_SHA256': pin['linux_amd64_sha256'],
        'MINTYX_LINUX_ARM64_SHA256': pin['linux_arm64_sha256'], 'CONCORD_RELEASE': 'true', 'LEAK_RIG': 'true',
    }))
    pubspec = root / 'pubspec.yaml'
    text, count = re.subn(
        r'(?m)^(    setup:\r?\n      build_assets: )true', r'\1false', pubspec.read_text(encoding='utf-8'))
    if count != 1:
        sys.exit('Cannot find the setup build_assets switch in pubspec.yaml')
    pubspec.write_text(text, encoding='utf-8')

    env = {**os.environ, 'MYNTRA_CONCORD_EXE': str(core), 'MYNTRA_CONCORD_HELPER': str(helper)}
    arguments = [
        '--release', '--no-pub', '--target=tool/leak/main_concord.dart', '--dart-define-from-file=env.json',
        f'--build-name={RELEASE}', '--build-number=1']
    if sys.platform == 'linux':
        run('flutter', 'build', 'linux', *arguments, cwd=root, env=env)
        built = root / 'build/linux/x64/release/bundle'
    elif sys.platform == 'darwin':
        env.update(
            XCODE_XCCONFIG_FILE=str(root / 'macos/Runner/Configs/Concord.xcconfig'),
            MYNTRA_CONCORD_EXCLUDED_ARCHS='x86_64', FLUTTER_MACOS_ARM64_ONLY='true')
        run('flutter', 'build', 'macos', *arguments, cwd=root, env=env)
        built = root / 'build/macos/Build/Products/Release/Myntra Concord.app'
    else:
        run('flutter', 'build', 'windows', '--flavor=concord', *arguments, cwd=root, env=env)
        built = next((root / 'build/windows').glob('**/runner/Release'))
    out.mkdir(parents=True, exist_ok=True)
    target = out / built.name if sys.platform == 'darwin' else out
    shutil.copytree(built, target, symlinks=True, dirs_exist_ok=True)


if __name__ == '__main__':
    main()

"""The system proxy of whichever desktop this is: watched, cleared, asked through."""
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import threading
import time

HERE = pathlib.Path(__file__).resolve().parent


def helper():
    if sys.platform == 'darwin':
        built = pathlib.Path(tempfile.mkdtemp(prefix='leak-rig-')) / 'system_macos'
        subprocess.run(['swiftc', '-O', str(HERE / 'system_macos.swift'), '-o', str(built)], check=True)
        return [str(built)]
    if sys.platform == 'win32':
        return [sys.executable, '-u', str(HERE / 'system_windows.py')]
    return ['/usr/bin/python3', '-u', str(HERE / 'system_linux.py')]


def clear(command):
    if sys.platform != 'darwin':
        subprocess.run([*command, 'clear'], check=True)
        return
    listed = subprocess.run(
        ['networksetup', '-listallnetworkservices'], capture_output=True, text=True, check=True).stdout
    for service in listed.splitlines()[1:]:
        if service.startswith('*'):
            continue
        for kind in ('webproxy', 'securewebproxy', 'socksfirewallproxy', 'autoproxy'):
            subprocess.run(['networksetup', f'-set{kind}state', service, 'off'], check=True)


def write_hosts(names):
    hosts = pathlib.Path(
        os.environ['SystemRoot'], 'System32/drivers/etc/hosts') if sys.platform == 'win32' else pathlib.Path('/etc/hosts')
    missing = [name for name in names if name not in hosts.read_text(errors='replace')]
    if not missing:
        return
    lines = ''.join(f'127.0.0.1 {name}\n' for name in missing)
    if sys.platform == 'win32':
        with hosts.open('a') as file:
            file.write('\n' + lines)
        subprocess.run(['ipconfig', '/flushdns'], check=True, stdout=subprocess.DEVNULL)
    else:
        subprocess.run(
            ['sudo', '-n', 'tee', '-a', str(hosts)], input='\n' + lines, text=True, check=True,
            stdout=subprocess.DEVNULL)


class ProxyWatch:
    """Each change the system announces, with the time it was announced."""

    def __init__(self, command):
        self.changes = []
        self._process = subprocess.Popen([*command, 'watch'], stdout=subprocess.PIPE, text=True, bufsize=1)
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self._process.stdout:
            change = json.loads(line)
            if not self.changes or self.changes[-1][1:] != (change['on'], change['detail']):
                self.changes.append((time.time(), change['on'], change['detail']))

    def between(self, start, end):
        return [change for change in self.changes if start <= change[0] < end]

    @property
    def on(self):
        return bool(self.changes) and self.changes[-1][1]

    def close(self):
        self._process.terminate()

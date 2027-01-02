"""The app under test: started, told what to do, watched and killed."""
import itertools
import json
import os
import pathlib
import socket
import subprocess
import sys
import threading
import time


class Refused(Exception):
    """The app answered a command with an error."""


class Driven:
    """An app that takes the commands of `driver.dart` on a loopback port."""

    def __init__(self):
        self.states = []
        self._ids = itertools.count(1)
        self._port = None
        self._watching = False

    def watch(self):
        if not self._watching:
            self._watching = True
            threading.Thread(target=self._watch, daemon=True).start()

    def _watch(self):
        while self._watching:
            state = self.state() or {'ready': False}
            if not self.states or self.states[-1][1] != state:
                self.states.append((time.time(), state))
            time.sleep(0.1)

    def do(self, verb, timeout=30, **arguments):
        with socket.create_connection(('127.0.0.1', self._port), timeout=timeout) as connection:
            command = {'id': next(self._ids), 'do': verb, **arguments}
            connection.sendall((json.dumps(command) + '\n').encode())
            answer = json.loads(connection.makefile().readline())
        if not answer['ok']:
            raise Refused(f"{verb}: {answer['error']}")
        return answer.get('value')

    def state(self):
        try:
            return self.do('state', timeout=2)
        except (OSError, ValueError, Refused):
            return None

    def wait_for(self, holds, seconds):
        deadline = time.time() + seconds
        while time.time() < deadline:
            state = self.state()
            if state and holds(state):
                return True
            time.sleep(0.1)
        return False


class App(Driven):
    def __init__(self, folder, home, log, extra=None):
        super().__init__()
        self._extra = extra or {}
        self.folder = pathlib.Path(folder)
        self.home = pathlib.Path(home)
        self.log = pathlib.Path(log)
        self._process = None
        if sys.platform == 'darwin':
            self.bin = next(self.folder.glob('*.app')) / 'Contents/MacOS'
            self._program = self.bin / 'Myntra Concord'
        else:
            self.bin = self.folder
            names = ['Myntra Concord.exe'] if sys.platform == 'win32' else ['myntra-concord', 'FlClash']
            self._program = next(self.bin / name for name in names if (self.bin / name).exists())
        suffix = '.exe' if sys.platform == 'win32' else ''
        self.core = next(
            path for path in (self.bin / f'{name}{suffix}' for name in ('mynthe', 'concord'))
            if path.exists() and not path.is_symlink())

    def start(self):
        with socket.socket() as probe:
            probe.bind(('127.0.0.1', 0))
            self._port = probe.getsockname()[1]
        # FLUTTER_TEST makes the app take every administrator prompt as turned
        # down, which is the machine the rig is about: no TUN and no block.
        env = {
            **os.environ, 'LEAK_RIG_PORT': str(self._port), 'LEAK_RIG_HOME': str(self.home),
            'FLUTTER_TEST': '1', 'FLCLASH_ACCEPT_DISCLAIMER': '1', **self._extra,
        }
        trace = os.environ.get('LEAK_RIG_TRACE')
        traced = ['strace', '-f', '-tt', '-e', 'trace=execve,wait4,waitid', '-o', trace] if trace else []
        self._process = subprocess.Popen(
            [*traced, str(self._program)], env=env, stdout=self.log.open('ab'), stderr=subprocess.STDOUT)
        deadline = time.time() + 60
        while time.time() < deadline:
            if self._process.poll() is not None:
                raise RuntimeError(f'the app exited with {self._process.returncode}')
            state = self.state()
            if state and state['ready']:
                break
            time.sleep(0.1)
        else:
            raise RuntimeError('the app did not get ready')
        self.watch()

    def subscription_file(self, identity):
        return self.home / 'profiles' / f'{identity}.yaml'

    def kill_core(self):
        name = self.core.name
        command = ['taskkill', '/F', '/IM', name] if sys.platform == 'win32' else ['pkill', '-9', '-x', name]
        subprocess.run(command, check=True, stdout=subprocess.DEVNULL)

    def hide_core(self):
        self.core.rename(self.core.with_name(f'{self.core.name}.away'))

    def return_core(self):
        away = self.core.with_name(f'{self.core.name}.away')
        if away.exists():
            away.rename(self.core)

    def kill(self):
        if self._process and self._process.poll() is None:
            self._process.kill()
            self._process.wait(10)

    def end_session(self):
        self._process.terminate()

    def wait_exit(self, timeout=20):
        self._process.wait(timeout)

    def stop_watching(self):
        self._watching = False

    def close(self):
        self._watching = False
        try:
            self.do('quit', timeout=5)
            self._process.wait(10)
        except (OSError, ValueError, Refused, subprocess.TimeoutExpired):
            self.kill()
        self.return_core()


def differences(before, after, where=''):
    """Where what was saved reads back as something else; new settings are fine."""
    if before is None or where == '.config.windowGeometry':
        return []
    if where == '.config.networkProps.pacScript':
        # The default of 5.2.0 ended in going direct, which the fix takes out.
        before = before.replace('; DIRECT"', '"')
    if where == '.config.networkProps.bypassDomain':
        # Once defaults, and taken out on the phone as well since 1.0.3.
        before = [host for host in before if host not in (
            '*zhihu.com', '*zhimg.com', '*jd.com', '100ime-iat-api.xfyun.cn', '*360buyimg.com')]
    if isinstance(before, dict) and isinstance(after, dict):
        return [
            found for key in before
            for found in differences(before[key], after.get(key), f'{where}.{key}')]
    if isinstance(before, list) and isinstance(after, list) and len(before) == len(after):
        return [found for index, pair in enumerate(zip(before, after))
                for found in differences(*pair, f'{where}[{index}]')]
    return [] if before == after else [f'{where}: {before!r} -> {after!r}']

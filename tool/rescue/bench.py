"""What both systems' walks share: the log, the probes and a stand-in server."""

import json
import os
import socket
import sqlite3
import subprocess
import sys
import threading
import time
import traceback

TARGET = '1.1.1.1'
NAMED = 'example.com'
BUNDLE = 'io.github.link2theworld.myntra.concord'
NAME = 'Myntra Concord'
HELPER = 'MyntraConcordHelper'
CUT, PROXIED, DIRECT = '断网', '走代理', '直连'
HIDDEN = {'creationflags': 0x08000000} if os.name == 'nt' else {}


def run(*command, seconds=60, **options):
    try:
        done = subprocess.run(
            [str(part) for part in command],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            timeout=seconds,
            **HIDDEN,
            **options,
        )
    except subprocess.TimeoutExpired:
        return 124, f'{seconds} 秒没做完'
    except OSError as error:
        return 127, str(error)
    return done.returncode, done.stdout.decode('utf-8', 'replace').strip()


def ask(host=TARGET, seconds=4):
    code, body = run(
        *('curl', '--silent', '--max-time', seconds, '--noproxy', '*'),
        f'http://{host}/',
        seconds=seconds + 10,
    )
    if code != 0:
        return CUT
    return PROXIED if body.startswith('via-') else DIRECT


def browse(browser, folder):
    """A real browser, which follows the system proxy as curl does not."""
    code, page = run(
        *(browser, '--headless=new', '--disable-gpu', '--no-first-run'),
        *('--no-sandbox', f'--user-data-dir={folder}', '--timeout=15000'),
        *('--dump-dom', f'https://{NAMED}/'),
        seconds=60,
    )
    if 'Example Domain' in page:
        return DIRECT
    start = page.find('ERR_')
    return f'打不开（{page[start:].split("<")[0][:40]}）' if start >= 0 else '打不开'


class Node(threading.Thread):
    """Stands in for a server: whatever is asked, it answers with its name."""

    def __init__(self):
        super().__init__(daemon=True)
        self.asked = []
        self.server = socket.create_server(('127.0.0.1', 0))
        self.port = self.server.getsockname()[1]
        self.start()

    def run(self):
        while True:
            client, _ = self.server.accept()
            threading.Thread(target=self._serve, args=(client,), daemon=True).start()

    def _serve(self, client):
        try:
            with client:
                client.settimeout(10)
                head = self._head(client)
                self.asked.append(head.split(b'\r\n')[0].decode('latin-1'))
                if head.startswith(b'CONNECT'):
                    client.sendall(b'HTTP/1.1 200 OK\r\n\r\n')
                    self._head(client)
                client.sendall(
                    b'HTTP/1.1 200 OK\r\nContent-Length: 5\r\n'
                    b'Connection: close\r\n\r\nvia-A'
                )
        except OSError:
            pass

    @staticmethod
    def _head(client):
        data = b''
        while b'\r\n\r\n' not in data:
            chunk = client.recv(4096)
            if not chunk:
                raise ConnectionError
            data += chunk
        return data


def seed(home, port, system_proxy):
    """The app's own files, as if a server had been added and picked."""
    row = {
        'id': 1,
        'type': 'file',
        'label': 'exam',
        'url': '',
        'extend_type': 'standard',
        'auto_update_duration_millis': 86400000,
        'auto_update': 0,
        'selected_map': '{}',
        'unfold_set': '[]',
    }
    database = sqlite3.connect(str(home / 'database.sqlite'), timeout=20)
    with database:
        database.execute(
            f'INSERT OR REPLACE INTO profiles ({", ".join(row)}) '
            f'VALUES ({", ".join("?" * len(row))})',
            list(row.values()),
        )
    database.close()
    (home / 'profiles').mkdir(exist_ok=True)
    (home / 'profiles' / '1.yaml').write_text(
        'proxies:\n'
        f'  - {{name: A, type: http, server: 127.0.0.1, port: {port}}}\n'
        "rules: ['MATCH,A']\n",
        encoding='utf-8',
    )
    path = home / 'shared_preferences.json'
    stored = json.loads(path.read_text(encoding='utf-8'))
    config = json.loads(stored['flutter.config'])
    config['currentProfileId'] = 1
    config['appSettingProps'].update(
        acceptedDisclaimerVersion=1,
        autoRun=True,
        autoUpdate=False,
        minimizeOnExit=False,
        silentLaunch=False,
    )
    config['patchClashConfig']['mode'] = 'global'
    config['networkProps']['systemProxy'] = system_proxy
    stored['flutter.config'] = json.dumps(config, ensure_ascii=False)
    path.write_text(json.dumps(stored, ensure_ascii=False), encoding='utf-8')


class Watch(threading.Thread):
    """Asks over and over while something else happens."""

    def __init__(self):
        super().__init__(daemon=True)
        self.seen = []
        self.began = time.monotonic()
        self.ended = False
        self.start()

    def run(self):
        while not self.ended:
            at = time.monotonic() - self.began
            answer = ask(seconds=1)
            if not self.seen or self.seen[-1][1] != answer:
                self.seen.append((at, answer))
            time.sleep(0.1)

    def stop(self):
        self.ended = True
        self.join(15)
        return '，'.join(f'{at:.1f} 秒起{answer}' for at, answer in self.seen)


class Exam:
    def __init__(self, folder):
        self.folder = folder
        self.file = open(folder / 'log.txt', 'w', encoding='utf-8')
        self.began = time.monotonic()
        self.failures = []
        self.title = ''

    def say(self, line):
        text = f'[{time.monotonic() - self.began:6.1f}] {line}'
        print(text, flush=True)
        self.file.write(text + '\n')
        self.file.flush()

    def shows(self, lines):
        for line in lines or ['（什么都没显示）']:
            self.say(f'    | {line}')

    def check(self, what, passed, detail=None):
        tail = '' if detail in (None, '', [], {}) else f'：{detail}'
        self.say(f'{"通过" if passed else "没过"} {what}{tail}')
        if not passed:
            self.failures.append(f'{self.title} / {what}{tail}')
        return passed

    def expect(self, want, what, seconds=30, host=TARGET):
        began = time.monotonic()
        answer = ask(host)
        while answer != want and time.monotonic() - began < seconds:
            time.sleep(0.3)
            answer = ask(host)
        spent = time.monotonic() - began
        return self.check(what, answer == want, f'{answer}，用了 {spent:.1f} 秒')

    def cut(self, what):
        answers = []
        for _ in range(3):
            answers.append(ask())
            time.sleep(1)
        answers.append(ask(NAMED))
        return self.check(what, set(answers) == {CUT}, '、'.join(answers))

    def case(self, title, body, *arguments):
        self.title = title
        self.say('')
        self.say(f'==== {title}')
        try:
            body(*arguments)
        except Exception:
            self.check('这一题走得完', False, traceback.format_exc())

    def close(self):
        self.say('')
        self.say('全部通过' if not self.failures else f'{len(self.failures)} 处没过')
        for failure in self.failures:
            self.say(f'  - {failure}')
        self.file.close()


def throwaway():
    env = os.environ
    if (
        env.get('GITHUB_ACTIONS') != 'true'
        or env.get('RUNNER_ENVIRONMENT') != 'github-hosted'
    ):
        sys.exit('This takes over the network: a machine that is thrown away only.')

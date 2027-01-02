"""Programs that follow the system proxy and never stop asking.

Chrome stays open and hears each change the way a person's browser does. The
second asker is the system's own HTTP stack, which starts afresh each time.
"""
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse

from servers import ASKED, PLAIN_PORT, TLS_PORT, _head, _path, _reply, _serve

HERE = pathlib.Path(__file__).resolve().parent

PAGE = '''<!doctype html><title>asking</title><script>
const plain = 'http://%s:%d/?by=browser&n=', tls = 'https://%s:%d/?n=';
const tally = {asked: 0, direct: 0, proxied: 0, failed: 0};
const wait = (ms) => new Promise((done) => setTimeout(done, ms));
async function askPlain() {
  for (let n = 1; ; n++) {
    tally.asked++;
    try {
      const answer = await fetch(plain + n, {cache: 'no-store', signal: AbortSignal.timeout(3000)});
      tally[(await answer.text()) === 'direct' ? 'direct' : 'proxied']++;
    } catch (_) { tally.failed++; }
    await wait(20);
  }
}
async function askTls() {
  for (let n = 1; ; n++) {
    try { await fetch(tls + n, {cache: 'no-store', mode: 'no-cors', signal: AbortSignal.timeout(3000)}); }
    catch (_) {}
    await wait(100);
  }
}
setInterval(() => fetch('/tally?' + new URLSearchParams(tally)), 250);
askPlain(); askTls();
</script>''' % (ASKED, PLAIN_PORT, ASKED, TLS_PORT)

CHROME = {
    'linux': 'google-chrome',
    'darwin': '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    'win32': os.path.join(os.environ.get('ProgramFiles', ''), 'Google/Chrome/Application/chrome.exe'),
}

FLAGS = [
    '--no-first-run', '--no-default-browser-check', '--disable-background-networking',
    '--disable-component-update', '--disable-sync', '--disable-extensions', '--password-store=basic',
    '--use-mock-keychain', '--disable-background-timer-throttling', '--disable-renderer-backgrounding',
    '--disable-backgrounding-occluded-windows', '--window-size=500,400',
]


class Browser:
    """The page comes from loopback, which the system proxy always leaves out."""

    name = 'browser'

    def __init__(self, ledger):
        self._tallies = []
        page = _serve('127.0.0.1', 0, self._page)
        self._profile = tempfile.mkdtemp(prefix='leak-rig-chrome-')
        self._process = subprocess.Popen(
            [CHROME[sys.platform], *FLAGS, f'--user-data-dir={self._profile}',
             f'http://127.0.0.1:{page.server_address[1]}/'],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def _page(self, connection):
        path = urllib.parse.urlsplit(_path(_head(connection)))
        if path.path == '/tally':
            counts = {key: int(value) for key, (value,) in urllib.parse.parse_qs(path.query).items()}
            self._tallies.append((time.time(), counts))
            _reply(connection, '')
        elif path.path == '/':
            _reply(connection, PAGE, kind='text/html')
        else:
            _reply(connection, '', status='404 Not Found')

    def asked(self, start, end):
        """How many requests the page made meanwhile, answered or not."""
        inside = [counts for at, counts in self._tallies if start <= at < end]
        if len(inside) < 2:
            return {'asked': 0, 'failed': 0}
        return {key: inside[-1][key] - inside[0][key] for key in ('asked', 'failed')}

    def close(self):
        self._process.terminate()


class SystemStack:
    """`ask` of the system's helper prints one JSON line for each request."""

    name = 'system'

    def __init__(self, command):
        self._lines = []
        url = f'http://{ASKED}:{PLAIN_PORT}/?by=system&n='
        self._process = subprocess.Popen([*command, 'ask', url], stdout=subprocess.PIPE, text=True, bufsize=1)
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self._process.stdout:
            try:
                self._lines.append((time.time(), json.loads(line)['answer']))
            except (ValueError, KeyError):
                pass

    def asked(self, start, end):
        inside = [answer for at, answer in self._lines if start <= at < end]
        return {'asked': len(inside), 'failed': sum(answer is None for answer in inside)}

    def close(self):
        self._process.terminate()

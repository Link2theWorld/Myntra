"""A terminal window of one account, pasted into and read as a person would."""

import fcntl
import os
import pty
import re
import select
import signal
import struct
import termios
import time

NOISE = re.compile(
    r'\x1b\[[0-?]*[ -/]*[@-~]|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[=>()78][0-9A-Z]?'
)
PROMPT = re.compile(r'[%$#] $')
ASKS = re.compile(rb'(?:^|[\r\n])Password:')
QUIET = 1.2


def _plain(data):
    text = NOISE.sub('', data.decode(errors='replace'))
    return text.replace('\r\n', '\n').replace('\r', '\n').replace('\x08', '')


class Window:
    def __init__(self, account, password):
        self.password = password
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.execvp('sudo', ['sudo', '-n', '/usr/bin/login', '-f', account])
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack('4H', 50, 500, 0, 0))
        self.greeting = self._read(30)

    def _read(self, seconds, answers=0):
        data, asked = b'', 0
        last = time.monotonic()
        deadline = last + seconds
        while time.monotonic() < deadline:
            ready, _, _ = select.select([self.fd], [], [], 0.2)
            if ready:
                try:
                    chunk = os.read(self.fd, 65536)
                except OSError:
                    break
                if not chunk:
                    break
                data += chunk
                last = time.monotonic()
                prompts = len(ASKS.findall(data))
                if asked < min(prompts, answers):
                    asked = prompts
                    time.sleep(0.3)
                    os.write(self.fd, self.password.encode() + b'\r')
                continue
            if time.monotonic() - last > QUIET and PROMPT.search(_plain(data)):
                break
        return _plain(data).replace(self.password, '***')

    def run(self, text, seconds=90):
        """What the window shows from the paste on; the password never does."""
        os.write(self.fd, b'\x1b[200~' + text.encode() + b'\x1b[201~')
        time.sleep(0.5)
        os.write(self.fd, b'\r')
        shown = self._read(seconds, answers=3)
        lines = [line.strip() for line in shown.split('\n')]
        lines = [line for line in lines if line not in ('', '%')]
        while lines and text in lines[0]:
            lines.pop(0)
        if lines and PROMPT.search(lines[-1] + ' '):
            lines.pop()
        return lines

    def close(self):
        try:
            os.write(self.fd, b'exit\r')
            time.sleep(0.5)
            os.kill(self.pid, signal.SIGHUP)
        except OSError:
            pass
        try:
            os.close(self.fd)
            os.waitpid(self.pid, os.WNOHANG)
        except OSError:
            pass

"""Watches, from outside an emulator, what the phone app sends out directly.

    python phone.py <app.apk> --out <folder> [--idle <minutes>] [--gate]

The names resolve to addresses set aside for documentation that this machine
answers for, so they are neither loopback nor a LAN to the phone. Everything
else the phone asks for lands on a sink that notes the name.
"""
import argparse
import json
import os
import pathlib
import socket
import struct
import subprocess
import sys
import threading
import time

import servers
from app import Driven

PACKAGE = 'io.github.link2theworld.myntra.dev'
PORT = 17899
RECORDER, NODE, SINK = '203.0.113.10', '203.0.113.20', '203.0.113.99'
# What the image's own apps ask for, app or no app.
SYSTEM_NAMES = (
    'gstatic.com', 'googleapis.com', 'google.com', 'android.com', 'ntp.org', 'gvt1.com', 'youtube.com',
    'googleusercontent.com', 'ytimg.com', 'ggpht.com')
# With `nc`, which every Android image has.
ASK = '''n=0
while true; do
  n=$((n + 1))
  answer="$(printf 'GET /?by=system&n=%%s HTTP/1.0\\r\\nHost: %s\\r\\n\\r\\n' "$n" \\
    | timeout 3 nc -w 2 %s %d 2>/dev/null | tail -n 1)"
  echo "$answer."
done
''' % (servers.ASKED, servers.ASKED, servers.PLAIN_PORT)


def adb(*arguments, check=True, timeout=120):
    return subprocess.run(
        ['adb', *arguments], check=check, timeout=timeout, capture_output=True, text=True, errors='replace').stdout.strip()


def start_emulator():
    """After the DNS server, or Android remembers that nobody answered."""
    subprocess.Popen(
        ['emulator', '-avd', 'rig', '-no-window', '-no-audio', '-no-boot-anim', '-no-snapshot',
         '-gpu', 'swiftshader_indirect', '-dns-server', '127.0.0.1'],
        stdout=open('emulator.log', 'w'), stderr=subprocess.STDOUT)
    adb('wait-for-device')
    for _ in range(150):
        if adb('shell', 'getprop', 'sys.boot_completed', check=False) == '1':
            return
        time.sleep(2)
    raise RuntimeError('the emulator did not boot')


class Names:
    """A DNS server that knows two addresses and remembers who was asked for."""

    def __init__(self):
        self.asked = []
        self._socket = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self._socket.bind(('127.0.0.1', 53))
        threading.Thread(target=self._serve, daemon=True).start()

    def _serve(self):
        while True:
            query, client = self._socket.recvfrom(4096)
            labels, at = [], 12
            while query[at]:
                labels.append(query[at + 1:at + 1 + query[at]].decode('latin-1'))
                at += 1 + query[at]
            name = '.'.join(labels).lower()
            kind = struct.unpack('>H', query[at + 1:at + 3])[0]
            self.asked.append((time.time(), name))
            address = RECORDER if name.endswith('leak-rig.test') else SINK
            answers = 1 if kind == 1 else 0
            reply = query[:2] + struct.pack('>HHHHH', 0x8180, 1, answers, 0, 0) + query[12:at + 5]
            if answers:
                reply += struct.pack('>HHHIH', 0xC00C, 1, 1, 1, 4) + socket.inet_aton(address)
            self._socket.sendto(reply, client)


class Sink:
    """Takes any connection, notes the name it was for and hangs up."""

    def __init__(self):
        self.seen = []
        for port in (80, 443):
            servers._serve(SINK, port, lambda connection, port=port: self._take(connection, port))

    def _take(self, connection, port):
        data = connection.recv(4096)
        name = self._server_name(data) if port == 443 else self._host(data)
        self.seen.append((time.time(), name, port))
        if port == 80:
            servers._reply(connection, b'', status='204 No Content')

    @staticmethod
    def _host(data):
        for line in data.split(b'\r\n'):
            if line.lower().startswith(b'host:'):
                return line[5:].strip().decode('latin-1')
        return ''

    @staticmethod
    def _server_name(data):
        try:
            at = 43
            at += 1 + data[at]
            at += 2 + int.from_bytes(data[at:at + 2], 'big')
            at += 1 + data[at] + 2
            while at < len(data):
                kind, size = struct.unpack('>HH', data[at:at + 4])
                if kind == 0:
                    return data[at + 9:at + 4 + size].decode('latin-1')
                at += 4 + size
        except (IndexError, struct.error):
            pass
        return ''


class Capture:
    """What left the emulator, as tcpdump on this machine saw it."""

    def __init__(self, file):
        self._file = str(file)
        self._process = subprocess.Popen(
            ['sudo', '-n', 'tcpdump', '-i', 'lo', '-n', '-U', '-w', self._file, 'dst net 203.0.113.0/24 and tcp'],
            stderr=subprocess.DEVNULL)

    def connections(self, start, end):
        """New connections by where they went, from the capture alone."""
        text = subprocess.run(
            ['sudo', '-n', 'tcpdump', '-tt', '-n', '-r', self._file, 'tcp[tcpflags] & (tcp-syn|tcp-ack) == tcp-syn'],
            capture_output=True, text=True).stdout
        found = {}
        for line in text.splitlines():
            parts = line.split()
            if len(parts) > 4 and start <= float(parts[0]) < end:
                address, _, port = parts[4].rstrip(':').rpartition('.')
                key = f'{address}:{port}' if address != NODE else 'node'
                found[key] = found.get(key, 0) + 1
        return found


class Phone(Driven):
    def __init__(self, apk):
        super().__init__()
        self._port = PORT
        adb('install', '-r', '-g', apk, timeout=300)
        adb('shell', 'appops', 'set', PACKAGE, 'ACTIVATE_VPN', 'allow')
        adb('forward', f'tcp:{PORT}', f'tcp:{PORT}')

    def launch(self):
        adb('shell', 'monkey', '-p', PACKAGE, '-c', 'android.intent.category.LAUNCHER', '1')

    def stop(self):
        adb('shell', 'am', 'force-stop', PACKAGE)
        time.sleep(2)

    def start(self):
        """The disclaimer waits for a sentence typed by hand, once."""
        for _ in range(5):
            self.launch()
            if self.wait_for(lambda state: True, 60):
                self.do('accept_disclaimer')
                if self.wait_for(lambda state: state['ready'], 30):
                    return
            self.stop()
        raise RuntimeError('the app did not get ready')


class Asker:
    def __init__(self):
        file = pathlib.Path('ask.sh')
        file.write_text(ASK)
        adb('push', str(file), '/data/local/tmp/ask.sh')
        self.lines = []
        self._processes = [
            subprocess.Popen(
                ['adb', 'shell', 'sh', '/data/local/tmp/ask.sh'], stdout=subprocess.PIPE, text=True, bufsize=1)
            for _ in range(3)]
        for process in self._processes:
            threading.Thread(target=self._read, args=(process,), daemon=True).start()

    def _read(self, process):
        for line in process.stdout:
            self.lines.append((time.time(), line.strip().rstrip('.')))

    def stop(self):
        for process in self._processes:
            process.kill()
        adb('shell', 'pkill', '-f', 'ask.sh', check=False)

    def counts(self, start, end):
        inside = [answer for at, answer in self.lines if start <= at < end]
        return {
            'asked': len(inside), 'direct': inside.count('direct'),
            'through': sum(answer.startswith('via-') for answer in inside), 'failed': inside.count('')}

    def only(self, way, quiet, seconds):
        deadline = time.time() + seconds
        while time.time() < deadline:
            time.sleep(0.5)
            counts = self.counts(time.time() - quiet, time.time())
            if counts[way] > 2 and counts[way] == counts['direct'] + counts['through']:
                return True
        return False


class Rig:
    def __init__(self, apk, out):
        self.out = pathlib.Path(out)
        self.ledger = servers.Ledger()
        self.network = servers.Network(self.ledger, bind=RECORDER, server=NODE)
        self.network.contents['A'] = self.network.profile('A')
        self.names, self.sink = Names(), Sink()
        self.capture = Capture(self.out / 'phone.pcap')
        start_emulator()
        adb('shell', 'settings', 'put', 'global', 'captive_portal_mode', '0')
        adb('shell', 'settings', 'put', 'global', 'private_dns_mode', 'off')
        adb('shell', 'svc', 'power', 'stayon', 'true')
        self.phone = Phone(apk)

    def direct_requests(self, start, end):
        """What the app itself sent out past any server, by where it went."""
        names = {}
        for at, name, _ in self.sink.seen:
            if start <= at < end and not name.endswith(SYSTEM_NAMES):
                names.setdefault(name, []).append(round(at - start, 1))
        return {
            'subscriptions': [
                round(at - start, 1) for at, route, _ in self.ledger.subscriptions
                if start <= at < end and route == 'direct'],
            'others': names,
            'captured': self.capture.connections(start, end),
        }

    def idle(self, minutes):
        """Left open and never connected, with a subscription due for an update."""
        self.phone.start()
        asker = Asker()
        if not asker.only('direct', 2, 90):
            raise RuntimeError(f'the recorder does not hear the phone: {asker.lines[-3:]}')
        asker.stop()
        # The first one may come straight from its server: there is no other way yet.
        self.subscription = self.phone.do(
            'add_subscription', url=self.network.url('A'), name='A', timeout=60)
        self.phone.do('make_due', id=self.subscription)
        time.sleep(5)
        self.phone.stop()
        start = time.time()
        self.phone.launch()
        time.sleep(minutes * 60)
        end = time.time()
        found = self.direct_requests(start, end)
        self.shot('idle')
        return {
            'key': 'phone_idle', 'number': '手机', 'title': '没连着，软件一直开着', 'watched': round(end - start),
            'valid': bool(self.phone.state()), **found,
            'passes': not found['subscriptions'] and not found['others']}

    def connect(self):
        self.phone.do('press_connect')
        if not self.phone.wait_for(lambda state: state['connected'], 60):
            raise RuntimeError(f'the app did not connect: {self.phone.state()}')

    def reconnects(self, times):
        """A setting only a new tunnel takes in, and the notice's restart."""
        asker = Asker()
        if not asker.only('direct', 2, 30):
            raise RuntimeError(
                f'the recorder does not hear the phone with nothing connected: {asker.lines[-3:]} '
                + adb('shell', f'ls /system/bin/curl; nc -w 2 {servers.ASKED} {servers.PLAIN_PORT} < /dev/null 2>&1', check=False))
        self.connect()
        if not asker.only('through', 3, 60):
            raise RuntimeError('the phone does not go through the app')
        rounds = []
        for turn in range(times):
            self.phone.do('set_vpn_ipv6', on=turn % 2 == 0)
            time.sleep(4)
            start = time.time()
            self.phone.do('tap_restart_notice', timeout=60)
            # The restart is only asked for by now, so a quiet start says nothing.
            time.sleep(5)
            settled = asker.only('through', 3, 30)
            end = time.time()
            hits = [hit.at for hit in self.ledger.between(start, end) if hit.route == 'direct']
            rounds.append({
                'watched': round(end - start, 1), 'settled': settled, 'direct': len(hits),
                'first': round(hits[0] - start, 2) if hits else None,
                'last': round(hits[-1] - start, 2) if hits else None,
                'asked': asker.counts(start, end), 'captured': self.capture.connections(start, end)})
        self.shot('restarted')
        self.phone.do('press_connect')
        heard = asker.only('direct', 2, 30)
        return {
            'key': 'phone_restart', 'number': '11', 'title': '连着时改要重启的设置，点提示重启', 'rounds': rounds,
            'valid': heard, 'passes': heard and all(not turn['direct'] and turn['settled'] for turn in rounds)}

    def shot(self, name):
        with (self.out / f'{name}.png').open('wb') as file:
            subprocess.run(['adb', 'exec-out', 'screencap', '-p'], stdout=file, check=False)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('apk')
    parser.add_argument('--out', required=True)
    parser.add_argument('--label', default='')
    parser.add_argument('--idle', type=float, default=45)
    parser.add_argument('--restarts', type=int, default=6)
    parser.add_argument('--gate', action='store_true')
    options = parser.parse_args()
    if os.environ.get('RUNNER_ENVIRONMENT') != 'github-hosted':
        sys.exit('The rig answers for the phone\'s whole network: a GitHub runner only.')
    out = pathlib.Path(options.out)
    out.mkdir(parents=True, exist_ok=True)
    rig = Rig(options.apk, out)
    results = []
    for walk in (lambda: rig.idle(options.idle), lambda: rig.reconnects(options.restarts)):
        try:
            results.append(walk())
        except Exception as error:
            rig.shot(f'failed-{len(results)}')
            results.append({'valid': False, 'passes': False, 'error': f'{type(error).__name__}: {error}'})
        print(json.dumps(results[-1], ensure_ascii=False), flush=True)
        (out / 'results.json').write_text(json.dumps(
            {'label': options.label, 'platform': 'android', 'results': results}, ensure_ascii=False, indent=1))
    (out / 'logcat.txt').write_text(adb('logcat', '-d', '-v', 'threadtime', check=False))
    if options.gate and not all(result['passes'] for result in results):
        sys.exit(1)


if __name__ == '__main__':
    main()

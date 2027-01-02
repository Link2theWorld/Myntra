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
import re
import socket
import struct
import subprocess
import sys
import threading
import time

import servers
from app import Driven, Refused, differences

PACKAGE = 'io.github.link2theworld.myntra.dev'
PORT = 17899
RECORDER, NODE, SINK = '203.0.113.10', '203.0.113.20', '203.0.113.99'
# What the image's own apps ask for, app or no app.
SYSTEM_NAMES = (
    'gstatic.com', 'googleapis.com', 'google.com', 'android.com', 'ntp.org', 'gvt1.com', 'youtube.com',
    'googleusercontent.com', 'ytimg.com', 'ggpht.com')
# What only another tunnel takes in.
SETTINGS = ('ipv6', 'dns', 'apps', 'system_proxy', 'bypass', 'routes', 'stack', 'mtu', 'congestion')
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
        self.seen.append((time.time(), name or f'nameless on {port}: {data[:24].hex()}', port))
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

    def first_start(self):
        """The disclaimer waits for a sentence typed by hand, once."""
        self.launch()
        if not self.wait_for(lambda state: True, 120):
            raise RuntimeError('the app did not start')
        self.do('accept_disclaimer')
        time.sleep(5)
        self.stop()
        self.start()

    def start(self):
        for _ in range(3):
            self.launch()
            if self.wait_for(lambda state: state['ready'], 60):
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
            for _ in range(6)]
        for process in self._processes:
            threading.Thread(target=self._read, args=(process,), daemon=True).start()

    def close(self):
        for process in self._processes:
            process.kill()

    def _read(self, process):
        for line in process.stdout:
            self.lines.append((time.time(), line.strip().rstrip('.')))

    def counts(self, start, end):
        inside = [answer for at, answer in self.lines if start <= at < end]
        return {
            'asked': len(inside), 'direct': inside.count('direct'),
            'through': sum(answer.startswith('via-') for answer in inside), 'failed': inside.count('')}

    def gap(self, start, end):
        """The longest time with no answer through the app."""
        good = [at for at, answer in self.lines if start <= at < end and answer.startswith('via-')]
        marks = [start, *good, end]
        return round(max(after - before for before, after in zip(marks, marks[1:])), 2)

    def only(self, way, quiet, seconds, since=0):
        deadline = time.time() + seconds
        while time.time() < deadline:
            time.sleep(0.5)
            counts = self.counts(max(since, time.time() - quiet), time.time())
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
        adb('shell', 'settings', 'put', 'global', 'captive_portal_mode', '0')
        adb('shell', 'svc', 'power', 'stayon', 'true')
        self.asker = None
        self.phone = Phone(apk)
        adb('logcat', '-G', '16M', check=False)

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
            # Names no app of the system's own asks for, looked up whether or not a connection followed.
            'looked_up': [
                [round(at - start, 1), name] for at, name in self.names.asked
                if start <= at < end and not name.endswith((*SYSTEM_NAMES, 'leak-rig.test'))][:60],
            'captured': self.capture.connections(start, end),
        }

    def idle(self, minutes):
        """Left open and never connected, with a subscription due for an update."""
        self.phone.first_start()
        # The first one may come straight from its server: there is no other way yet.
        self.subscription = self.subscribe()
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

    def subscribe(self):
        for _ in range(4):
            try:
                return self.phone.do('add_subscription', url=self.network.url('A'), name='A', timeout=60)
            except Refused as error:
                # The emulator's network is late now and then.
                print(error, flush=True)
                time.sleep(10)
        raise RuntimeError('the phone never got its subscription')

    def connect(self):
        self.phone.do('press_connect')
        if not self.phone.wait_for(lambda state: state['connected'], 60):
            raise RuntimeError(f'the app did not connect: {self.phone.state()}')
        if not self.asker.only('through', 3, 60):
            raise RuntimeError('the phone does not go through the app')

    def disconnect(self):
        """Seconds until the phone has its own network back, or None."""
        start = time.time()
        self.phone.do('disconnect')
        if not self.asker.only('direct', 2, 40):
            return None
        return round(next(at for at, answer in self.asker.lines if at > start and answer == 'direct') - start, 1)

    def change(self):
        """A setting only a new tunnel takes in, and the tap on the notice."""
        self.phone.do('set_vpn_ipv6', on=not self.phone.state()['ipv6'])
        time.sleep(2)
        self.phone.do('tap_restart_notice', timeout=60)

    def span(self, start, end):
        hits = [hit.at for hit in self.ledger.between(start, end) if hit.route == 'direct']
        return {
            'watched': round(end - start, 1), 'direct': len(hits),
            'first': round(hits[0] - start, 2) if hits else None,
            'last': round(hits[-1] - start, 2) if hits else None,
            'asked': self.asker.counts(start, end), 'gap': self.asker.gap(start, end),
            'captured': self.capture.connections(start, end)}

    def heard(self):
        """Nothing counts as silence unless the recorder can hear the phone."""
        if not self.asker.only('direct', 2, 30):
            raise RuntimeError(f'the recorder does not hear the phone: {self.asker.lines[-3:]}')

    def notice(self):
        """What the run's own notification says."""
        text = adb('shell', 'dumpsys', 'notification', '--noredact', check=False)
        lines = [line.strip() for line in text.splitlines()]
        return [line for line in lines if line.startswith(('android.title=', 'android.text=')) or 'actions=' in line][:12]

    def tunnels(self):
        # The shell may not list interfaces, but the system names each network's.
        text = adb('shell', 'dumpsys', 'connectivity', check=False)
        return len(set(re.findall(r'^ *NetworkAgentInfo\{.*?InterfaceName: (tun\d+)', text, re.M)))

    def reconnects(self, times):
        """Settings that need another tunnel, with traffic running."""
        self.heard()
        self.connect()
        rounds = []
        tunnels = self.tunnels()
        for what, on in [(what, on) for on in (True, False) for what in SETTINGS][:times]:
            time.sleep(1)
            self.phone.do('set_tunnel', what=what, on=on)
            time.sleep(2)
            start = time.time()
            self.phone.do('tap_restart_notice', timeout=60)
            time.sleep(2)
            # Which apps go through changes only after a yes, asked for elsewhere.
            asked = self.phone.do('answer', yes=False)
            if asked:
                self.phone.do('set_tunnel', what=what, on=not on)
            time.sleep(4)
            settled = self.asker.only('through', 3, 30)
            rounds.append({'what': what, 'asked_first': asked, 'settled': settled, **self.span(start, time.time())})
        self.shot('restarted')
        back = self.disconnect()
        return {
            'key': 'restart', 'rounds': rounds, 'back': back, 'tunnels': tunnels, 'tunnels_left': self.tunnels(),
            'passes': tunnels == 1 and back is not None and all(not turn['direct'] and turn['settled'] for turn in rounds)}

    def agreed(self):
        """A yes to the gap Android leaves when a VPN changes its apps."""
        self.heard()
        self.connect()
        self.phone.do('set_tunnel', what='apps', on=True)
        time.sleep(2)
        self.phone.do('tap_restart_notice', timeout=60)
        time.sleep(1)
        self.shot('apps-question')
        start = time.time()
        asked = self.phone.do('answer', yes=True)
        time.sleep(6)
        settled = self.asker.only('through', 3, 30)
        found = self.span(start, time.time())
        # Another change now leaves the apps alone, so it has no gap.
        again = time.time()
        self.phone.do('set_tunnel', what='mtu', on=True)
        time.sleep(2)
        self.phone.do('tap_restart_notice', timeout=60)
        time.sleep(6)
        after = self.span(again, time.time())
        self.phone.do('set_tunnel', what='apps', on=False)
        self.phone.do('set_tunnel', what='mtu', on=False)
        back = self.disconnect()
        return {
            'key': 'apps_changed_after_yes', 'asked_first': asked, 'settled': settled, **found, 'after': after,
            'back': back, 'passes': asked and settled and not after['direct'] and back is not None}

    def kept(self):
        """The system gives no new tunnel: the run stays on the one it has."""
        self.heard()
        self.connect()
        ipv6 = self.phone.state()['ipv6']
        self.phone.do('refuse', what='establish', on=True)
        start = time.time()
        self.change()
        time.sleep(15)
        found = self.span(start, time.time())
        self.shot('kept')
        self.phone.do('refuse', what='establish', on=False)
        state = self.phone.state()
        still = self.asker.only('through', 3, 10)
        back = self.disconnect()
        return {
            'key': 'establish_refused', **found, 'state': state, 'still': still, 'back': back,
            'passes': still and not found['direct'] and state['ipv6'] == ipv6 and back is not None}

    def held(self):
        """The Core takes no tunnel: everything waits until it does."""
        self.heard()
        self.connect()
        self.phone.do('refuse', what='tun', on=True)
        start = time.time()
        self.change()
        time.sleep(5)
        early = {'state': self.phone.state(), 'notice': self.notice()}
        time.sleep(7)
        self.shot('held-retrying')
        time.sleep(18)
        end = time.time()
        late = {'state': self.phone.state(), 'notice': self.notice()}
        self.shot('held')
        found = self.span(start, end)
        self.phone.do('refuse', what='tun', on=False)
        reconnect = time.time()
        self.phone.do('press_connect')
        again = self.asker.only('through', 3, 40)
        after = self.span(reconnect, time.time())
        # Held once more, and back by itself within the retries.
        self.phone.do('refuse', what='tun', on=True)
        alone = time.time()
        self.change()
        time.sleep(3)
        self.phone.do('refuse', what='tun', on=False)
        healed = self.asker.only('through', 3, 20)
        healing = self.span(alone, time.time())
        # And let go this time.
        self.phone.do('refuse', what='tun', on=True)
        self.change()
        time.sleep(4)
        back = self.disconnect()
        tunnels = self.tunnels()
        self.phone.do('refuse', what='tun', on=False)
        return {
            'key': 'core_refused', **found, 'early': early, 'late': late, 'again': again, 'after': after,
            'healed': healed, 'healing': healing,
            'back': back, 'tunnels_left': tunnels,
            'passes': again and healed and back is not None and not tunnels and not any(
                part['direct'] for part in (found, after, healing))}

    def broken(self):
        """A subscription the Core cannot load: the run stays on the one before."""
        self.heard()
        self.connect()
        self.network.contents['B'] = self.network.profile('B')
        before = self.phone.state()['subscription']
        other = self.phone.do('add_subscription', url=self.network.url('B'), name='B', timeout=60)
        self.phone.do('break_subscription', id=other, content=(
            'proxies:\n  - {name: B, type: nonsense, server: 203.0.113.20, port: 1}\n'
            'proxy-groups:\n  - {name: Exit, type: select, proxies: [B]}\nrules:\n  - MATCH,Exit\n'))
        start = time.time()
        self.phone.do('use_subscription', id=other)
        time.sleep(20)
        found = self.span(start, time.time())
        state = self.phone.state()
        self.shot('broken')
        still = self.asker.only('through', 3, 10)
        back = self.disconnect()
        self.phone.do('use_subscription', id=before)
        self.phone.do('delete_subscription', id=other)
        return {
            'key': 'broken_subscription', **found, 'state': state, 'still': still, 'back': back,
            'passes': still and not found['direct'] and state['subscription'] == before and back is not None}

    def emptied(self):
        """A subscription without one server, which the Core would answer with its own network."""
        self.heard()
        self.connect()
        before = self.phone.state()['subscription']
        self.network.contents['B'] = self.network.profile('B')
        other = self.phone.do('add_subscription', url=self.network.url('B'), name='B', timeout=60)
        self.phone.do('break_subscription', id=other, content='proxies: []\nproxy-groups: []\nrules: []\n')
        start = time.time()
        self.phone.do('use_subscription', id=other)
        time.sleep(20)
        found = self.span(start, time.time())
        state = self.phone.state()
        self.shot('emptied')
        still = self.asker.only('through', 3, 10)
        back = self.disconnect()
        self.phone.do('use_subscription', id=before)
        self.phone.do('delete_subscription', id=other)
        return {
            'key': 'empty_subscription', **found, 'state': state, 'still': still, 'back': back,
            'passes': still and not found['direct'] and state['subscription'] == before and back is not None}

    def interrupted(self, times=5):
        """A disconnect in the middle of a change wins, and nothing stays behind."""
        self.heard()
        rounds = []
        for turn in range(times):
            self.connect()
            self.change()
            time.sleep(0.1 * turn)
            back = self.disconnect()
            time.sleep(3)
            rounds.append({
                'back': back, 'tunnels_left': self.tunnels(), 'connected': self.phone.state()['connected']})
        return {
            'key': 'disconnect_while_changing', 'rounds': rounds,
            'passes': all(
                turn['back'] is not None and not turn['tunnels_left'] and not turn['connected'] for turn in rounds)}

    def tapped(self):
        """Twenty-one taps on the tile at once end connected, with one tunnel."""
        component = f'{PACKAGE}/com.follow.clash.TileService'
        adb('shell', 'cmd', 'statusbar', 'add-tile', component, check=False)
        time.sleep(3)
        adb('shell', 'for i in $(seq 21); do cmd statusbar click-tile ' + component + '; done', check=False)
        most = 0
        for _ in range(20):
            most = max(most, self.tunnels())
            time.sleep(1)
        connected = self.phone.state()['connected']
        agrees = self.asker.only('through' if connected else 'direct', 2, 20)
        self.shot('tapped')
        return {
            'key': 'taps', 'connected': connected, 'agrees': agrees, 'most_tunnels': most,
            'passes': connected and agrees and most == 1}

    def killed(self):
        """The process dies and the system brings the service back, with no app open. Which of its
        services the system takes first is chance, so it dies more than once."""
        adb('root', check=False)
        adb('wait-for-device')
        adb('forward', f'tcp:{PORT}', f'tcp:{PORT}')
        self.asker.close()
        self.asker = Asker()
        rounds = []
        for _ in range(5):
            self.heard()
            self.connect()
            self.asker.only('through', 3, 30)
            adb('shell', 'input', 'keyevent', 'KEYCODE_HOME')
            time.sleep(3)
            start = time.time()
            adb('shell', f'kill -9 $(pidof {PACKAGE})')
            time.sleep(1)
            again = self.asker.only('through', 3, 90, since=start + 1)
            found = self.span(start, time.time())
            log = adb('logcat', '-d', '-v', 'threadtime', '-t', '4000', check=False)
            restarts = [line for line in log.splitlines() if PACKAGE in line and (
                'Scheduling restart' in line or 'Start proc' in line or 'has died' in line)][-4:]
            self.phone.start()
            rounds.append({**found, 'again': again, 'back': self.disconnect(), 'log': restarts})
        # The system itself takes a second, and nothing of the app is left to hold what goes out.
        return {
            'key': 'killed', 'rounds': rounds,
            'passes': all(r['again'] and r['back'] is not None and (r['last'] or 0) < 6 for r in rounds)}

    def updated(self, apk, seconds):
        """Connected, with the app off the screen, as its new version goes in over it."""
        self.heard()
        self.connect()
        before = self.phone.do('data')
        adb('shell', 'input', 'keyevent', 'KEYCODE_HOME')
        time.sleep(3)
        start = time.time()
        adb('install', '-r', apk, timeout=300)
        installed = time.time()
        again = self.asker.only('through', 3, seconds, since=installed)
        found = {
            'installed': round(installed - start, 1), 'again': again, **self.span(start, time.time()),
            'notice': self.notice()}
        self.shot(f'updated-{"alone" if again else "waiting"}')
        self.phone.start()
        found['connected'] = self.phone.state()['connected']
        found['changed'] = differences(before, self.phone.do('data'))
        return found

    def update_from_released(self):
        """1.0.3 writes nothing down that says it was connected, so a press brings it back."""
        found = self.updated(self.fixed, 20)
        if not found['connected']:
            self.phone.do('press_connect')
        found['after_a_press'] = self.asker.only('through', 3, 60)
        found['back'] = self.disconnect()
        return {
            'key': 'update_from_released', **found,
            'passes': found['after_a_press'] and not found['changed'] and found['back'] is not None}

    def update(self):
        """The fixed version over itself: back with no app open, and not when it was off."""
        rounds = []
        for _ in range(3):
            found = self.updated(self.fixed, 90)
            found['back'] = self.disconnect()
            rounds.append(found)
        adb('install', '-r', self.fixed, timeout=300)
        time.sleep(20)
        stays_off = self.asker.only('direct', 3, 20) and not self.tunnels()
        return {
            'key': 'update', 'rounds': rounds, 'stays_off': stays_off,
            'passes': stays_off and all(
                turn['again'] and turn['connected'] and not turn['changed'] and turn['back'] is not None
                for turn in rounds)}

    def taken(self):
        """The system takes its consent back, as it does for another VPN app."""
        self.heard()
        self.connect()
        adb('shell', 'appops', 'set', PACKAGE, 'ACTIVATE_VPN', 'ignore')
        self.change()
        time.sleep(6)
        state = self.phone.state()
        self.shot('taken')
        adb('shell', 'appops', 'set', PACKAGE, 'ACTIVATE_VPN', 'allow')
        heard = self.asker.only('direct', 2, 30)
        return {'key': 'taken_over', 'state': state, 'passes': heard and not state['connected'] and not self.tunnels()}

    def caught_up(self):
        """What was due while nothing was connected goes through the run."""
        self.phone.do('make_due', id=self.subscription)
        self.heard()
        start = time.time()
        self.connect()
        time.sleep(25)
        return {
            'key': 'due_after_connecting',
            'updates': [
                [round(at - start, 1), route] for at, route, _ in self.ledger.subscriptions if at >= start],
            'others': [[round(at - start, 1), route, host] for at, route, host, _ in self.ledger.others if at >= start][:20],
            'back': self.disconnect(),
            'passes': any(
                at >= start and route.startswith('via-') for at, route, _ in self.ledger.subscriptions) and not any(
                at >= start and route == 'direct' for at, route, _ in self.ledger.subscriptions)}

    def prepare(self):
        self.phone.first_start()
        self.subscription = self.subscribe()
        time.sleep(8)

    def recover(self):
        """Every walk starts from an app that runs and is not connected."""
        adb('shell', 'appops', 'set', PACKAGE, 'ACTIVATE_VPN', 'allow')
        self.phone.stop()
        self.phone.start()
        for what in ('establish', 'tun'):
            self.phone.do('refuse', what=what, on=False)
        if self.phone.state()['connected']:
            self.phone.do('disconnect')
            time.sleep(5)
        if self.asker:
            self.asker.close()
        self.asker = Asker()

    def shot(self, name):
        with (self.out / f'{name}.png').open('wb') as file:
            subprocess.run(['adb', 'exec-out', 'screencap', '-p'], stdout=file, check=False)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('apk')
    parser.add_argument('--out', required=True)
    parser.add_argument('--label', default='')
    parser.add_argument('--old', help='the released app, under the same signature, to update from')
    parser.add_argument('--walk', choices=('idle', 'changes', 'upgrade'), required=True)
    parser.add_argument('--idle', type=float, default=45)
    parser.add_argument('--restarts', type=int, default=18)
    options = parser.parse_args()
    if os.environ.get('RUNNER_ENVIRONMENT') != 'github-hosted':
        sys.exit('The rig answers for the phone\'s whole network: a GitHub runner only.')
    out = pathlib.Path(options.out)
    out.mkdir(parents=True, exist_ok=True)
    rig = Rig(options.old or options.apk, out)
    rig.fixed = options.apk
    if options.walk == 'idle':
        walks = [lambda: rig.idle(options.idle), rig.caught_up]
    elif options.walk == 'upgrade':
        walks = [rig.update_from_released, rig.update]
        rig.prepare()
    else:
        walks = [
            lambda: rig.reconnects(options.restarts), rig.agreed, rig.kept, rig.held, rig.broken, rig.emptied, rig.killed,
            rig.interrupted, rig.taken, rig.tapped]
        rig.prepare()
    results = []
    for walk in walks:
        try:
            if options.walk != 'idle' or results:
                rig.recover()
            results.append(walk())
        except Exception as error:
            rig.shot(f'failed-{len(results)}')
            results.append({
                'key': getattr(walk, '__name__', ''), 'passes': False, 'error': f'{type(error).__name__}: {error}'})
        print(json.dumps(results[-1], ensure_ascii=False), flush=True)
        (out / 'results.json').write_text(json.dumps(
            {'label': options.label, 'results': results}, ensure_ascii=False, indent=1))
    (out / 'logcat.txt').write_text(adb('logcat', '-d', '-v', 'threadtime', check=False))


if __name__ == '__main__':
    main()

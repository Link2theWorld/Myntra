"""Walks every path of `paths.py` on a desktop and writes what leaked.

    python desk.py <folder of the built app> --out <folder> [--only key,...] [--gate]

It writes the hosts file and the system proxy, so it refuses to run anywhere but
a GitHub runner. `--gate` fails where a path did not do what it should, which is
how a fixed app is accepted.
"""
import argparse
import json
import os
import pathlib
import socket
import subprocess
import sys
import tempfile
import time
import traceback

import paths
import system
from app import App, Refused
from askers import Browser, SystemStack
from servers import ASKED, SUBSCRIPTIONS, Ledger, Network

PORT = 17890
ASKERS = ('browser', 'system')


class Rig:
    Refused = Refused

    def __init__(self, folder, out, patient):
        self.out = pathlib.Path(out)
        self.patient = self.patient_wait() if patient and sys.platform == 'linux' else {}
        self.folder = folder
        self.ledger = Ledger()
        self.network = Network(self.ledger)
        self.helper = system.helper()
        self.clear_proxy()
        self.watch = system.ProxyWatch(self.helper)
        self.askers = [Browser(self.ledger), SystemStack(self.helper)]
        self._held = []

    def patient_wait(self):
        library = pathlib.Path(tempfile.mkdtemp(prefix='leak-rig-')) / 'patient_wait.so'
        source = pathlib.Path(__file__).with_name('patient_wait.c')
        subprocess.run(['cc', '-shared', '-fPIC', '-o', str(library), str(source)], check=True)
        return {'LD_PRELOAD': str(library)}

    def clear_proxy(self):
        system.clear(self.helper)

    def mark(self):
        self.started = time.time()

    def direct_since_mark(self):
        return sum(hit.route == 'direct' for hit in self.ledger.between(self.started, time.time()))

    def held(self):
        """Holding must have let nothing out; only from here on is direct right."""
        self.early += self.direct_since_mark()
        self.mark()

    def agree(self):
        self.held()
        self.app.do('answer', yes=True)

    def reopen_askers(self):
        for asker in self.askers:
            asker.close()
        self.askers = [Browser(self.ledger), SystemStack(self.helper)]

    def note(self, what):
        self.notes.append((time.time(), what))

    def free_port(self):
        with socket.socket() as probe:
            probe.bind(('127.0.0.1', 0))
            return probe.getsockname()[1]

    def taken_port(self):
        self._held.append(paths.occupy())
        return self._held[-1].getsockname()[1]

    def wait_for(self, holds, seconds):
        return self.app.wait_for(holds, seconds)

    def each_asker(self, direct, quiet, seconds):
        """Until every asker went the one way for `quiet` seconds and none the other."""
        deadline = time.time() + seconds
        while time.time() < deadline:
            time.sleep(0.25)
            hits = self.ledger.between(time.time() - quiet, time.time())
            ways = {hit.asker: set() for hit in hits}
            for hit in hits:
                ways[hit.asker].add(hit.route == 'direct')
            if all(ways.get(asker) == {direct} for asker in ASKERS):
                return True
        return False

    def settled(self, seconds):
        return self.each_asker(direct=False, quiet=2, seconds=seconds)

    def prepare(self, path, home):
        self.network.contents = {name: self.network.profile(name) for name in path.names}
        self.app = App(self.folder, home, self.out / 'app.log', None if path.plain else self.patient)
        self.app.start()
        self.ids = {
            name: self.app.do('add_subscription', url=self.network.url(name), name=name) for name in path.names}
        self.app.do('set_port', port=PORT)
        self.app.do('set_system_proxy', on=True)
        # Past the two seconds a changed setting waits before it is applied.
        time.sleep(4)
        if not path.connected:
            return
        self.app.do('press_connect')
        if not self.wait_for(lambda state: state['connected'], 30):
            raise RuntimeError(f'the app did not connect: {self.app.state()}')
        if self.app.state()['guard'] in ('protected', 'blocked') or self.app.state()['authorized']:
            raise RuntimeError('this machine is guarded; the rig is about one that is not')
        if path.plain:
            time.sleep(3)
        elif not self.settled(20):
            raise RuntimeError(f'the askers do not go through the app; the proxy went {self.watch.changes[-3:]}')

    def walk(self, path):
        self.notes, self.early = [], 0
        result = {
            'key': path.key, 'number': path.number, 'title': path.title, 'expects': path.expects, 'valid': False}
        with tempfile.TemporaryDirectory(prefix='leak-rig-home-', ignore_cleanup_errors=True) \
                if sys.version_info >= (3, 10) else tempfile.TemporaryDirectory(prefix='leak-rig-home-') as home:
            try:
                self.prepare(path, home)
                time.sleep(2)
                self.mark()
                path.act(self)
                time.sleep(max(0, self.started + path.seconds - time.time()))
                result.update(self.judge(path, time.time()))
            except Exception as error:
                traceback.print_exc()
                result['error'] = f'{type(error).__name__}: {error}'
            finally:
                self.app.close()
                self.app.kill()
                for holder in self._held:
                    holder.close()
                self._held.clear()
                self.clear_proxy()
        # The same recorder has to hear every asker once nothing is in the way.
        result['recorder_hears'] = self.each_asker(direct=True, quiet=1, seconds=15)
        result['valid'] = 'error' not in result and result['recorder_hears']
        return result

    def judge(self, path, end):
        start = self.started

        def since(at):
            return round(at - start, 2)

        hits = self.ledger.between(start, end)
        direct = [hit for hit in hits if hit.route == 'direct']
        through = [hit for hit in hits if hit.route != 'direct']
        state = self.app.state() or {}
        first = direct[0].at if direct else None
        last = direct[-1].at if direct else None
        late = {hit.asker for hit in through if end - hit.at < 3}
        came_back = bool(direct) and any(hit.at > last for hit in through) and end - last > 1
        return {
            'watched': since(end),
            'asked': {asker.name: asker.asked(start, end) for asker in self.askers},
            'direct': {
                name: sum(hit.asker == name for hit in direct) for name in (*ASKERS, 'tls')},
            'through': len(through),
            'goes_through': late.issuperset(ASKERS),
            'before_the_choice': self.early,
            'proxy_left': self.watch.on,
            'first': since(first) if direct else None,
            'last': since(last) if direct else None,
            'longest_without': round(max(
                later - earlier for earlier, later in zip(
                    [start, *(hit.at for hit in through)], [*(hit.at for hit in through), end])), 2),
            'lasts_to_the_end': bool(direct) and end - last < 1 and not came_back,
            'proxy': [[since(at), on, detail] for at, on, detail in self.watch.between(start, end)],
            'connected': state.get('connected', False),
            'recovery': state.get('recovery'),
            'reason': state.get('reason'),
            'subscriptions_direct': sum(
                start <= at < end and route == 'direct' for at, route, _ in self.ledger.subscriptions),
            'states': [
                [since(at), {key: value for key, value in state.items() if key != 'reason'}]
                for at, state in self.app.states if at >= start],
            'notes': [[since(at), what] for at, what in self.notes],
        }


def passes(path, result):
    if not result['valid']:
        return False
    leaked = sum(result['direct'].values())
    if path.goes_through and not result['goes_through']:
        return False
    if path.expects == 'heard':
        return all(result['direct'][name] for name in (*ASKERS, 'tls'))
    if path.expects == 'open':
        return not result['before_the_choice'] and not result['proxy_left'] and bool(
            leaked) and result['first'] < 5 and path.ends_connected in (None, result['connected'])
    if path.expects == 'arrives':
        return result['connected'] and (not leaked or result['watched'] - result['last'] > 5)
    return not leaked and not result['subscriptions_direct'] and path.ends_connected in (None, result['connected'])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('app')
    parser.add_argument('--out', required=True)
    parser.add_argument('--label', default='')
    parser.add_argument('--only', default='')
    parser.add_argument('--patient', action='store_true', help='see patient_wait.c')
    parser.add_argument('--gate', action='store_true')
    options = parser.parse_args()
    if os.environ.get('RUNNER_ENVIRONMENT') != 'github-hosted':
        sys.exit('The rig takes the system proxy and the hosts file: a GitHub runner only.')
    out = pathlib.Path(options.out)
    out.mkdir(parents=True, exist_ok=True)
    system.write_hosts([ASKED, SUBSCRIPTIONS])
    rig = Rig(options.app, out, options.patient)
    if not rig.each_asker(direct=True, quiet=1, seconds=60):
        sys.exit('The recorder does not hear the askers with no proxy set: the rig is useless here.')
    chosen = [
        path for path in paths.PATHS
        if sys.platform in path.systems and (not options.only or path.key in options.only.split(','))]
    results = []
    for path in [path for path in chosen for _ in range(path.times)]:
        result = rig.walk(path)
        result['passes'] = passes(path, result)
        result['known'] = sys.platform in path.known
        results.append(result)
        (out / 'results.json').write_text(json.dumps(
            {'label': options.label, 'platform': sys.platform, 'results': results}, ensure_ascii=False, indent=1))
        shown = {key: result.get(key) for key in (
            'valid', 'direct', 'before_the_choice', 'proxy_left', 'first', 'last', 'lasts_to_the_end', 'connected',
            'recovery', 'notes', 'error')}
        print(f"{'PASS' if result['passes'] else 'KNOWN' if result['known'] else 'FAIL'} {path.key}: {json.dumps(shown)}", flush=True)
    for asker in rig.askers:
        asker.close()
    rig.watch.close()
    if options.gate and not all(result['passes'] or result['known'] for result in results):
        sys.exit(1)


if __name__ == '__main__':
    main()

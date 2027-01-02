"""Everything a sample needs from the network, on the loopback.

It serves subscriptions, rule sets, scripts, icon sets and WebDAV, stands in for
two HTTP proxy nodes, and takes what the driver reports. No name or address here
belongs to a real server.
"""

import argparse
import base64
import hashlib
import json
import pathlib
import re
import select
import socket
import socketserver
import threading
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

LOCAL_NAMES = {'127.0.0.1', 'localhost', 'sub.myntra.test'}
UUID = '00000000-0000-4000-8000-000000000001'
REALITY_KEY = base64.urlsafe_b64encode(bytes(range(1, 33))).decode().rstrip('=')


def _bech32(prefix, data):
    charset = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l'

    def polymod(values):
        check = 1
        for value in values:
            top = check >> 25
            check = (check & 0x1FFFFFF) << 5 ^ value
            for bit, step in enumerate(
                (0x3B6A57B2, 0x26508E6D, 0x1EA119FA, 0x3D4233DD, 0x2A1462B3)
            ):
                check ^= step if top >> bit & 1 else 0
        return check

    bits = ''.join(f'{byte:08b}' for byte in data)
    bits += '0' * (-len(bits) % 5)
    words = [int(bits[i : i + 5], 2) for i in range(0, len(bits), 5)]
    spread = [ord(c) >> 5 for c in prefix] + [0] + [ord(c) & 31 for c in prefix]
    check = polymod(spread + words + [0] * 6) ^ 1
    words += [check >> 5 * (5 - i) & 31 for i in range(6)]
    return prefix + '1' + ''.join(charset[word] for word in words)


AGE_KEY = _bech32('age-secret-key-', hashlib.sha256(b'myntra sample key').digest()).upper()


def nodes(port_a, port_b, renamed=False):
    first = 'Tokyo 01 · 1Gbps' if renamed else 'Tokyo 01'
    return [
        {'name': first, 'type': 'http', 'server': '127.0.0.1', 'port': port_a},
        {'name': '🇸🇬 Singapore 02', 'type': 'http', 'server': '127.0.0.1', 'port': port_b},
        {
            'name': 'Los Angeles SS',
            'type': 'ss',
            'server': 'la.example.net',
            'port': 8388,
            'cipher': 'aes-256-gcm',
            'password': 'sample-password',
        },
        {
            'name': 'Frankfurt REALITY',
            'type': 'vless',
            'server': 'fra.example.net',
            'port': 443,
            'uuid': UUID,
            'network': 'tcp',
            'udp': True,
            'tls': True,
            'flow': 'xtls-rprx-vision',
            'servername': 'www.example.com',
            'client-fingerprint': 'chrome',
            'reality-opts': {'public-key': REALITY_KEY, 'short-id': '0123abcd'},
        },
        {
            'name': 'Seoul HY2',
            'type': 'hysteria2',
            'server': 'sel.example.net',
            'port': 443,
            'password': 'sample-password',
            'sni': 'www.example.com',
        },
    ]


def profile(port_a, port_b, renamed=False, groups=('PROXY', 'Auto', 'Streaming')):
    """YAML 1.2 reads JSON, which needs no quoting rules of its own."""
    servers = nodes(port_a, port_b, renamed)
    names = [node['name'] for node in servers]
    main, auto, media = groups
    return json.dumps(
        {
            'mode': 'rule',
            'proxies': servers,
            'proxy-groups': [
                {'name': main, 'type': 'select', 'proxies': [auto, *names]},
                {
                    'name': auto,
                    'type': 'url-test',
                    'proxies': names[:2],
                    'url': 'http://probe.example.com/generate_204',
                    'interval': 3600,
                },
                {'name': media, 'type': 'select', 'proxies': [main, *names]},
            ],
            'rules': [
                f'DOMAIN-SUFFIX,video.example.com,{media}',
                'IP-CIDR,192.0.2.0/24,DIRECT,no-resolve',
                f'MATCH,{main}',
            ],
        },
        ensure_ascii=False,
        indent=2,
    )


RULE_SETS = {
    '/rules/ads.yaml': 'payload:\n  - DOMAIN-SUFFIX,ads.example.com\n  - DOMAIN-KEYWORD,tracker\n',
    '/rules/cdn.txt': '+.cdn.example.com\nimg.example.com\n',
}
SCRIPT = (
    'function main(config) {\n'
    "  config['log-level'] = 'warning';\n"
    '  return config;\n'
    '}\n'
)
PIXEL = base64.b64decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='
)


class State:
    def __init__(self, out, plan, base, node_ports):
        self.out = pathlib.Path(out)
        self.out.mkdir(parents=True, exist_ok=True)
        self.plan = plan
        self.base = base
        self.ports = node_ports
        self.renamed = False
        self.visit = None
        self.dav = {}
        self.lock = threading.Lock()

    def note(self, line):
        with self.lock, (self.out / 'server.log').open('a', encoding='utf-8') as log:
            log.write(line + '\n')


class Web(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    state = None

    def log_message(self, *args):
        pass

    def _body(self):
        return self.rfile.read(int(self.headers.get('content-length') or 0))

    def _send(self, status, body=b'', headers=()):
        self.state.note(f'{self.command} {self.path.split("?")[0]} {status}')
        body = body if isinstance(body, bytes) else body.encode()
        self.send_response(status)
        for name, value in headers:
            self.send_header(name, value)
        self.send_header('content-length', str(len(body)))
        self.end_headers()
        if self.command != 'HEAD':
            self.wfile.write(body)

    def do_GET(self):
        state = self.state
        path = urllib.parse.urlsplit(self.path).path
        usage = (
            'subscription-userinfo',
            'upload=1073741824; download=5368709120; total=107374182400; expire=1924992000',
        )
        name = urllib.parse.quote('主力订阅.yaml')
        if path == '/plan.json':
            return self._send(200, json.dumps(state.plan, ensure_ascii=False))
        if path == '/control/rename':
            state.renamed = True
            return self._send(200, 'ok')
        if path == '/control/visit':
            site = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)['site'][0]
            return self._send(200, state.visit(site))
        if path == '/sub/main':
            disposition = ('content-disposition', f"attachment; filename*=UTF-8''{name}")
            return self._send(
                200, profile(*state.ports, state.renamed), [usage, disposition]
            )
        if path == '/sub/plain':
            return self._send(200, profile(*state.ports, groups=('节点选择', '自动', '视频')))
        if path == '/sub/age':
            import pyrage

            identity = pyrage.x25519.Identity.from_str(AGE_KEY)
            text = profile(*state.ports, groups=('Secret', 'Fast', 'Media')).encode()
            return self._send(
                200, pyrage.encrypt(text, [identity.to_public()], armored=True), [usage]
            )
        if path in RULE_SETS:
            return self._send(200, RULE_SETS[path])
        if path == '/scripts/remote.js':
            return self._send(200, SCRIPT)
        if path == '/icons.json':
            icons = [
                {'name': f'icon_{index}.png', 'url': f'{state.base}/icons/{index}.png'}
                for index in range(3)
            ]
            return self._send(200, json.dumps({'name': 'Sample icons', 'icons': icons}))
        if path.startswith('/icons/'):
            return self._send(200, PIXEL, [('content-type', 'image/png')])
        if path.startswith('/dav/') and path in state.dav:
            return self._send(200, state.dav[path])
        return self._send(404)

    do_HEAD = do_GET

    def do_POST(self):
        name = urllib.parse.unquote(self.path.rsplit('/', 1)[-1])
        if not re.fullmatch(r'[\w.-]+', name):
            return self._send(400)
        body = self._body()
        if name == 'log':
            with (self.state.out / 'driver.log').open('ab') as log:
                log.write(body + b'\n')
            print('driver:', body.decode(errors='replace'), flush=True)
        else:
            (self.state.out / name).write_bytes(body)
        return self._send(200, 'ok')

    def do_OPTIONS(self):
        self._send(200, headers=[('dav', '1'), ('allow', 'OPTIONS, GET, PUT, MKCOL, PROPFIND')])

    def do_MKCOL(self):
        self._send(201)

    def do_PUT(self):
        path = urllib.parse.urlsplit(self.path).path
        self.state.dav[path] = self._body()
        (self.state.out / 'webdav.zip').write_bytes(self.state.dav[path])
        self._send(201)

    def do_PROPFIND(self):
        self._body()
        self._send(207, '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:"/>')


class Node(socketserver.BaseRequestHandler):
    """An HTTP proxy that answers for the whole internet by itself."""

    state = None

    def handle(self):
        try:
            self._serve()
        except OSError:
            pass

    def _serve(self):
        head = self._head()
        if not head:
            return
        line = head.split(b'\r\n')[0].decode(errors='replace')
        method, target = (line.split(' ') + ['', ''])[:2]
        if method == 'CONNECT':
            host, _, port = target.rpartition(':')
            self.request.sendall(b'HTTP/1.1 200 OK\r\n\r\n')
            if host in LOCAL_NAMES:
                return self._join(int(port), b'')
            head = self._head()
            if not head or not head.startswith((b'GET', b'HEAD')):
                return
            return self._answer(head.split(b' ')[1].decode(errors='replace'))
        url = urllib.parse.urlsplit(target)
        if url.hostname in LOCAL_NAMES:
            return self._join(url.port or 80, head)
        self._answer(url.path)

    def _head(self):
        data = b''
        self.request.settimeout(20)
        while b'\r\n\r\n' not in data:
            chunk = self.request.recv(65536)
            if not chunk or chunk[0] == 0x16 and not data:
                return b''
            data += chunk
        return data

    def _answer(self, path):
        size = re.match(r'/bytes/(\d+)', path)
        if path.startswith('/generate_204'):
            self.request.sendall(b'HTTP/1.1 204 No Content\r\nconnection: close\r\n\r\n')
            return
        body = b'x' * int(size[1]) if size else b'sample'
        self.request.sendall(
            b'HTTP/1.1 200 OK\r\nconnection: close\r\ncontent-length: %d\r\n\r\n' % len(body) + body
        )

    def _join(self, port, head):
        with socket.create_connection(('127.0.0.1', port), 5) as other:
            other.sendall(head)
            self.request.settimeout(None)
            while True:
                ready, _, _ = select.select([self.request, other], [], [], 20)
                if not ready:
                    return
                for source in ready:
                    data = source.recv(65536)
                    if not data:
                        return
                    (other if source is self.request else self.request).sendall(data)


class _Nodes(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


def start(out, plan, base, port=18080, node_ports=(18081, 18082)):
    """Serves until the process ends."""
    state = State(out, plan, base, node_ports)
    web = type('SampleWeb', (Web,), {'state': state})
    servers = [ThreadingHTTPServer(('127.0.0.1', port), web)]
    servers[0].daemon_threads = True
    for node_port in node_ports:
        node = type('SampleNode', (Node,), {'state': state})
        servers.append(_Nodes(('127.0.0.1', node_port), node))
    for server in servers:
        threading.Thread(target=server.serve_forever, daemon=True).start()
    return state


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--out', required=True)
    parser.add_argument('--plan', required=True)
    parser.add_argument('--base', default='http://127.0.0.1:18080')
    options = parser.parse_args()
    start(options.out, json.loads(pathlib.Path(options.plan).read_text('utf-8')), options.base)
    print('serving', flush=True)
    threading.Event().wait()

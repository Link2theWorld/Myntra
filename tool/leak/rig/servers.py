"""What the askers reach: a recorder, a stand-in node and a subscription server.

The recorder sits at the address the made-up name resolves to, so whatever
arrives there went out directly. The node answers in the recorder's place, so
whatever arrives there went through the app.
"""
import collections
import socket
import socketserver
import threading
import time
import urllib.parse

ASKED = 'asked.leak-rig.test'
SUBSCRIPTIONS = 'subscriptions.leak-rig.test'
PLAIN_PORT = 18080
TLS_PORT = 18443
SUBSCRIPTION_PORT = 18090
UUID = '6f1a7c34-0a5e-4d0f-9f0c-2f5a3a5d1c77'

Hit = collections.namedtuple('Hit', 'at route asker number')


class Ledger:
    """Every request seen, with the time it arrived."""

    def __init__(self):
        self._lock = threading.Lock()
        self.hits = []
        self.subscriptions = []
        self.others = []
        self.tallies = {}

    def hit(self, route, asker, number):
        with self._lock:
            self.hits.append(Hit(time.time(), route, asker, number))

    def subscription(self, route, path):
        with self._lock:
            self.subscriptions.append((time.time(), route, path))

    def other(self, route, host, port):
        with self._lock:
            self.others.append((time.time(), route, host, port))

    def between(self, start, end):
        with self._lock:
            return [hit for hit in self.hits if start <= hit.at < end]


class _Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True
    request_queue_size = 256

    def handle_error(self, request, client_address):
        pass


def _serve(address, port, handle):
    class Handler(socketserver.BaseRequestHandler):
        def handle(self):
            self.request.settimeout(10)
            handle(self.request)

    server = _Server((address, port), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def _head(connection):
    data = b''
    while b'\r\n\r\n' not in data and len(data) < 65536:
        chunk = connection.recv(4096)
        if not chunk:
            break
        data += chunk
    return data


def _path(head):
    parts = head.split(b'\r\n', 1)[0].split(b' ')
    return parts[1].decode('latin-1') if len(parts) > 1 else '/'


def _reply(connection, body, kind='text/plain', status='200 OK'):
    body = body.encode() if isinstance(body, str) else body
    connection.sendall(
        (f'HTTP/1.1 {status}\r\nContent-Type: {kind}\r\n'
         f'Content-Length: {len(body)}\r\nCache-Control: no-store\r\n'
         'Access-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n').encode() + body)


class Network:
    """Starts every server. `contents` maps a subscription's name to its text."""

    def __init__(self, ledger, bind='127.0.0.1', nodes=('A', 'B', 'C'), server='127.0.0.1'):
        self.ledger = ledger
        self.contents = {}
        self.server = server
        self.nodes = {}
        _serve(bind, PLAIN_PORT, lambda c: self._answer(c, 'direct'))
        _serve(bind, TLS_PORT, lambda c: self._tls(c, 'direct'))
        _serve(bind, SUBSCRIPTION_PORT, lambda c: self._subscription(c, 'direct'))
        for name in nodes:
            node = _serve(server, 0, lambda c, name=name: self._node(c, name))
            self.nodes[name] = node.server_address[1]

    def _answer(self, connection, route):
        asker, number = self._asker(_path(_head(connection)))
        self.ledger.hit(route, asker, number)
        _reply(connection, route)

    @staticmethod
    def _asker(path):
        query = urllib.parse.parse_qs(urllib.parse.urlsplit(path).query)
        return query.get('by', ['unknown'])[0], int(query.get('n', ['0'])[0])

    def _tls(self, connection, route):
        """A certificate is not needed to learn which way the client came."""
        if connection.recv(1):
            self.ledger.hit(route, 'tls', 0)

    def _subscription(self, connection, route):
        path = urllib.parse.urlsplit(_path(_head(connection))).path
        self.ledger.subscription(route, path)
        content = self.contents.get(path.strip('/'))
        if content is None:
            _reply(connection, 'gone', status='404 Not Found')
        else:
            _reply(connection, content, kind='application/yaml')

    def _node(self, connection, name):
        """VLESS over plain TCP, which both Cores dial without more settings."""
        def read(size):
            data = b''
            while len(data) < size:
                chunk = connection.recv(size - len(data))
                if not chunk:
                    raise ConnectionError('the Core hung up')
                data += chunk
            return data

        read(17)
        read(read(1)[0])
        read(1)
        port = int.from_bytes(read(2), 'big')
        kind = read(1)[0]
        if kind == 2:
            host = read(read(1)[0]).decode()
        else:
            family = socket.AF_INET if kind == 1 else socket.AF_INET6
            host = socket.inet_ntop(family, read(4 if kind == 1 else 16))
        connection.sendall(b'\0\0')
        route = f'via-{name}'
        if port == PLAIN_PORT:
            self._answer(connection, route)
        elif port == TLS_PORT:
            self._tls(connection, route)
        elif port == SUBSCRIPTION_PORT:
            self._subscription(connection, route)
        else:
            self.ledger.other(route, host, port)
            if port == 80 and _head(connection):
                _reply(connection, b'', status='204 No Content')

    def profile(self, *names, extra=''):
        nodes = ''.join(
            f'  - {{name: {name}, type: vless, server: {self.server}, port: {self.nodes[name]}, '
            f'uuid: {UUID}, udp: false}}\n' for name in names)
        return (f'proxies:\n{nodes}proxy-groups:\n  - {{name: Exit, type: select, '
                f'proxies: [{", ".join(names)}]}}\n{extra}rules:\n  - MATCH,Exit\n')

    def link(self, name):
        return f'vless://{UUID}@{self.server}:{self.nodes[name]}?encryption=none&security=none&type=tcp#{name}'

    def url(self, name):
        return f'http://{SUBSCRIPTIONS}:{SUBSCRIPTION_PORT}/{name}'

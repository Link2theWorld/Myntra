"""The server at the far end of the line.

It answers requests for the record address itself and writes down when each came
in. Anything else it carries on to the real network, so that the runner still
reaches GitHub while the app has taken the machine over.
"""

import argparse
import asyncio
import json
import os
import re
import socket
import struct
import subprocess

from clock import now

RECORD = "203.0.113.10"
BODY = b"HTTP/1.1 204 No Content\r\nContent-Length: 0\r\n\r\n"


class Way:
    """The way out past the app: the Core's own group and the real adapter."""

    def __init__(self, adapter):
        self.adapter = adapter
        self.group = None
        self.checked = 0.0

    def _core_group(self):
        if now() - self.checked > 1:
            self.checked = now()
            rules = subprocess.run(
                ["nft", "list", "table", "inet", "myntra_killswitch"],
                capture_output=True,
                text=True,
            ).stdout
            found = re.search(r"skgid (\d+)", rules)
            self.group = int(found[1]) if found else None
        return self.group

    def open(self, kind):
        made = socket.socket(socket.AF_INET, kind)
        group = self._core_group()
        if group is not None:
            made.close()
            os.setegid(group)
            try:
                made = socket.socket(socket.AF_INET, kind)
            finally:
                os.setegid(0)
        made.setsockopt(
            socket.SOL_SOCKET, socket.SO_BINDTODEVICE, self.adapter.encode()
        )
        made.setblocking(False)
        return made


class BoundWay:
    """The way out by the number of the real adapter, where nothing but the
    routes leads into the app."""

    def __init__(self, option, value):
        self.option = option
        self.value = value

    def open(self, kind):
        made = socket.socket(socket.AF_INET, kind)
        made.setsockopt(socket.IPPROTO_IP, self.option, self.value)
        made.setblocking(False)
        return made


class Node:
    def __init__(self, way, resolver, log):
        self.way = way
        self.resolver = resolver
        self.log = log
        self.names = {}

    def note(self, what, detail):
        self.log.write(json.dumps([now(), what, detail]) + "\n")
        self.log.flush()

    async def lookup(self, name):
        if name in self.names:
            return self.names[name]
        loop = asyncio.get_running_loop()
        question = (
            struct.pack(">HHHHHH", 7, 0x100, 1, 0, 0, 0)
            + b"".join(
                bytes([len(part)]) + part.encode("idna") for part in name.split(".")
            )
            + b"\0\0\1\0\1"
        )
        with self.way.open(socket.SOCK_DGRAM) as asker:
            await loop.sock_connect(asker, (self.resolver, 53))
            await loop.sock_sendall(asker, question)
            answer = await asyncio.wait_for(loop.sock_recv(asker, 4096), 3)
        at = len(question)
        for _ in range(struct.unpack(">H", answer[6:8])[0]):
            while answer[at] and answer[at] < 192:
                at += answer[at] + 1
            at += 2 if answer[at] >= 192 else 1
            kind, _, _, size = struct.unpack(">HHIH", answer[at : at + 10])
            at += 10
            if kind == 1:
                self.names[name] = socket.inet_ntoa(answer[at : at + 4])
                return self.names[name]
            at += size
        raise OSError("no address")

    async def serve(self, reader, writer):
        try:
            head = await reader.readexactly(18)
            await reader.readexactly(head[17])
            command, port, kind = struct.unpack(">BHB", await reader.readexactly(4))
            if kind == 1:
                host = socket.inet_ntoa(await reader.readexactly(4))
            elif kind == 2:
                size = (await reader.readexactly(1))[0]
                host = (await reader.readexactly(size)).decode()
            else:
                await reader.readexactly(16)
                return
            writer.write(b"\0\0")
            if host == RECORD and port != 80:
                self.note("refused", port)
            elif host == RECORD:
                await self.record(reader, writer)
            elif command == 2:
                await self.carry_datagrams(host, port, reader, writer)
            else:
                await self.carry(host, port, reader, writer)
        except (OSError, asyncio.IncompleteReadError, asyncio.TimeoutError):
            pass
        finally:
            writer.close()

    async def record(self, reader, writer):
        while True:
            head = await reader.readuntil(b"\r\n\r\n")
            path = head.split(b" ", 2)[1].decode()
            self.note("record", path)
            if path.startswith("/bytes/"):
                size = int(path.split("/")[2])
                writer.write(
                    b"HTTP/1.1 200 OK\r\nContent-Length: %d\r\n\r\n" % size
                    + bytes(size)
                )
            else:
                writer.write(BODY)
            await writer.drain()

    async def carry(self, host, port, reader, writer):
        self.note("carry", port)
        loop = asyncio.get_running_loop()
        if not re.fullmatch(r"[\d.]+", host):
            host = await self.lookup(host)
        out = self.way.open(socket.SOCK_STREAM)
        try:
            await asyncio.wait_for(loop.sock_connect(out, (host, port)), 10)
            far_reader, far_writer = await asyncio.open_connection(sock=out)
        except BaseException:
            out.close()
            raise
        try:
            await asyncio.gather(
                self.pump(reader, far_writer), self.pump(far_reader, writer)
            )
        finally:
            far_writer.close()

    @staticmethod
    async def pump(source, target):
        while data := await source.read(65536):
            target.write(data)
            await target.drain()
        if target.can_write_eof():
            target.write_eof()

    async def carry_datagrams(self, host, port, reader, writer):
        self.note("datagrams", port)
        loop = asyncio.get_running_loop()
        if not re.fullmatch(r"[\d.]+", host):
            host = await self.lookup(host)
        with self.way.open(socket.SOCK_DGRAM) as out:
            await loop.sock_connect(out, (host, port))

            async def back():
                while True:
                    data = await loop.sock_recv(out, 65536)
                    writer.write(struct.pack(">H", len(data)) + data)
                    await writer.drain()

            returning = asyncio.ensure_future(back())
            try:
                while True:
                    size = struct.unpack(">H", await reader.readexactly(2))[0]
                    await loop.sock_sendall(out, await reader.readexactly(size))
            finally:
                returning.cancel()


def notes(path, since=0.0, what=None):
    """What the node wrote down since a moment, all of it or of one kind."""
    found = []
    with open(path) as log:
        for line in log:
            at, kind, detail = json.loads(line)
            if at >= since and what in (None, kind):
                found.append((at, kind, detail))
    return found


async def serve(address, port, log_path, way, resolver="8.8.8.8", ready=None):
    """Runs until the loop ends. While the app blocks the network the [way] of
    Windows and macOS leads nowhere, and only the record address answers."""
    with open(log_path, "w") as log:
        node = Node(way, resolver, log)
        server = await asyncio.start_server(node.serve, address, port, backlog=1024)
        node.note("ready", port)
        if ready:
            ready.set()
        async with server:
            await server.serve_forever()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--address", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=18443)
    parser.add_argument("--adapter", required=True)
    parser.add_argument("--resolver", default="8.8.8.8")
    parser.add_argument("--log", required=True)
    args = parser.parse_args()
    os.umask(0o022)
    way = Way(args.adapter)
    asyncio.run(serve(args.address, args.port, args.log, way, args.resolver))


if __name__ == "__main__":
    main()

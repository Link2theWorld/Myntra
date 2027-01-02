"""The Python end of the hand inside the app."""

import json
import socket


class Hand:
    PORT = 18999

    def __init__(self, connection):
        self.connection = connection
        self.lines = connection.makefile("r", encoding="utf-8")

    @classmethod
    def reach(cls):
        try:
            return cls(socket.create_connection(("127.0.0.1", cls.PORT), 1))
        except OSError:
            return None

    def ask(self, **what):
        self.connection.settimeout(120)
        self.connection.sendall((json.dumps(what, ensure_ascii=False) + "\n").encode())
        answer = json.loads(self.lines.readline())
        if "error" in answer:
            raise RuntimeError(answer["error"])
        return answer["ok"]

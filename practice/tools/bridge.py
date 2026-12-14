#!/usr/bin/env python3
"""A client for RevaMP's test bridge (mods/revamp/bridge.gd).

As a library:
    from bridge import Bridge
    game = Bridge(port)
    game("ping")["value"]
    game("call /root/Main/Players/1 teleport [Vector3(0, 2, 5)]")

From a shell:
    python3 tools/bridge.py PORT 'get /root/Main/Car global_position' 'hold forward 2'

Each command is one line; each reply one JSON object: {"ok": true, "value": ..., "text": ...} or
{"ok": false, "error": ...}. Standard library only.
"""
import json
import socket
import sys


class Bridge:
    def __init__(self, port, host="127.0.0.1", timeout=60.0):
        self.sock = socket.create_connection((host, port), timeout=timeout)
        self.sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.file = self.sock.makefile("rb")
        self.timeout = timeout

    def send(self, line):
        """Sends a command without waiting for its reply (read it later with receive())."""
        self.sock.sendall((line.strip() + "\n").encode())

    def receive(self, timeout=None):
        self.sock.settimeout(timeout or self.timeout)
        line = self.file.readline()
        if not line:
            raise ConnectionError("the game closed the bridge")
        return json.loads(line)

    def __call__(self, line, timeout=None):
        self.send(line)
        return self.receive(timeout)

    def value(self, line, timeout=None):
        """The command's value; raises if it failed."""
        reply = self(line, timeout)
        if not reply.get("ok"):
            raise RuntimeError(f"{line}: {reply.get('error', reply)}")
        return reply.get("value")

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return 2
    game = Bridge(int(sys.argv[1]))
    for line in sys.argv[2:]:
        print(json.dumps(game(line), indent=1))
    game.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())

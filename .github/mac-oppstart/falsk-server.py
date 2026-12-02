#!/usr/bin/env python3
"""Falsk Skjold-server for oppstartstesten av Mac-appen (.github/workflows/mac-oppstart.yml).

Svarer på det appen spør om ved oppstart: /api/system/info, /api/me og /api/qualities. Alt annet får en tom liste,
så appen må tåle svar den ikke venter seg. Hver forespørsel skrives til stdout (vises i jobbloggen).
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

INFO = {
    "name": "Falsk testserver", "version": "test", "setupRequired": False, "remoteUrl": None, "isRemote": False,
    "profiles": {"enabled": False}, "engine": {"mode": "jellyfin"}, "liveTv": {"channels": 0},
    "freeFilms": {"enabled": False},
}
USER = {
    "id": "test-bruker", "username": "test", "name": "Test", "isAdmin": True, "isKid": False,
    "avatar": {"kind": "emoji", "value": "T", "bg": "#F0C46A"}, "preferences": {},
}
QUALITIES = [{"id": "original", "label": "Original"}]


class Handler(BaseHTTPRequestHandler):
    def _send(self, body, status=200):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _answer(self):
        path = self.path.split("?")[0]
        auth = "med token" if self.headers.get("Authorization") else "uten token"
        print(f"FALSK-SERVER {self.command} {self.path} ({auth})", flush=True)
        if path == "/api/system/info":
            return self._send(INFO)
        if path == "/api/me":
            return self._send(USER)
        if path == "/api/qualities":
            return self._send(QUALITIES)
        if self.command in ("POST", "PUT", "PATCH", "DELETE"):
            return self._send({})
        return self._send([])

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = _answer

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 7979
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()

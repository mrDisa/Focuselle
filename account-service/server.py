"""Loopback-only account service for exercising the Focuselle account contract.

This is a development environment, not an internet-facing identity provider.
"""
import argparse
import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import time
import uuid
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

USERNAME = re.compile(r"[a-z0-9_]{3,32}\Z")
TOKEN = re.compile(r"[A-Za-z0-9_-]{43}\Z")
SESSION_SECONDS = 24 * 60 * 60
MAX_BODY = 4096


def derive(password, salt):
    return hashlib.scrypt(password.encode("utf-8"), salt=salt,
                          n=2**17, r=8, p=1, maxmem=256 * 1024 * 1024)


def digest(token):
    return hashlib.sha256(token.encode("ascii")).digest()


class Accounts:
    def __init__(self, path, now=time.time):
        self.now = now
        self.db = sqlite3.connect(path)
        self.db.execute("PRAGMA foreign_keys=ON")
        self.db.executescript("""
            CREATE TABLE IF NOT EXISTS accounts (
                id TEXT PRIMARY KEY, username TEXT UNIQUE NOT NULL,
                salt BLOB NOT NULL, password_hash BLOB NOT NULL
            );
            CREATE TABLE IF NOT EXISTS sessions (
                token_hash BLOB PRIMARY KEY, account_id TEXT NOT NULL
                REFERENCES accounts(id) ON DELETE CASCADE,
                expires_at INTEGER NOT NULL
            );
        """)
        self.dummy_salt = secrets.token_bytes(32)

    @staticmethod
    def credentials(body):
        if not isinstance(body, dict) or set(body) != {"username", "password"}:
            raise ValueError
        username, password = body["username"], body["password"]
        if not isinstance(username, str) or not USERNAME.fullmatch(username):
            raise ValueError
        if not isinstance(password, str) or len(password) < 12 or len(password.encode("utf-8")) > 128:
            raise ValueError
        return username, password

    def authenticate(self, body, register=False):
        username, password = self.credentials(body)
        with self.db:
            row = self.db.execute("SELECT id, salt, password_hash FROM accounts WHERE username=?",
                                  (username,)).fetchone()
            if register:
                salt = secrets.token_bytes(32)
                password_hash = derive(password, salt)
                if row:
                    return 409, {"error": "username_unavailable"}
                account_id = str(uuid.uuid4())
                self.db.execute("INSERT INTO accounts VALUES (?,?,?,?)",
                                (account_id, username, salt, password_hash))
            else:
                password_hash = derive(password, row[1] if row else self.dummy_salt)
                if not row or not hmac.compare_digest(password_hash, row[2]):
                    return 401, {"error": "invalid_credentials"}
                account_id = row[0]
            expiry = int(self.now()) + SESSION_SECONDS
            token = secrets.token_urlsafe(32)
            self.db.execute("DELETE FROM sessions WHERE expires_at<=?", (int(self.now()),))
            self.db.execute("INSERT INTO sessions VALUES (?,?,?)", (digest(token), account_id, expiry))
            return (201 if register else 200), {
                "token": token, "expiresAt": expiry,
                "account": {"id": account_id, "username": username}
            }

    def profile(self, token):
        if token is None:
            return 401, {"error": "invalid_session"}
        row = self.db.execute("""
            SELECT a.id, a.username FROM sessions s JOIN accounts a ON s.account_id=a.id
            WHERE s.token_hash=? AND s.expires_at>?
        """, (digest(token), int(self.now()))).fetchone()
        return (200, {"id": row[0], "username": row[1]}) if row else (401, {"error": "invalid_session"})

    def logout(self, token):
        if token is None:
            return 401, {"error": "invalid_session"}
        with self.db:
            self.db.execute("DELETE FROM sessions WHERE token_hash=?", (digest(token),))
        return 200, {"ok": True}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        # Never log account identifiers, passwords, bearer tokens or request bodies.
        pass

    def setup(self):
        super().setup()
        self.connection.settimeout(8)

    def send_json(self, status, value):
        body = json.dumps(value, separators=(",", ":")).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(body)
        self.close_connection = True

    def authorized_host(self):
        # No wildcard hosts or browser-origin requests: protect a loopback service
        # against DNS rebinding and drive-by requests.
        return (self.headers.get("Host") == f"127.0.0.1:{self.server.server_port}"
                and not self.headers.get("Origin"))

    def read_json(self):
        if self.headers.get_content_type() != "application/json":
            raise ValueError
        size = int(self.headers.get("Content-Length", "0"))
        if not 0 < size <= MAX_BODY or self.headers.get("Transfer-Encoding"):
            raise ValueError
        return json.loads(self.rfile.read(size))

    def bearer(self):
        value = self.headers.get("Authorization", "")
        if value.startswith("Bearer ") and TOKEN.fullmatch(value[7:]):
            return value[7:]
        return None

    def do_GET(self):
        if not self.authorized_host():
            self.send_json(403, {"error": "forbidden"})
        elif self.path == "/v1/account":
            self.send_json(*self.server.accounts.profile(self.bearer()))
        else:
            self.send_json(404, {"error": "not_found"})

    def do_POST(self):
        if not self.authorized_host():
            self.send_json(403, {"error": "forbidden"})
            return
        if self.path == "/v1/logout":
            self.send_json(*self.server.accounts.logout(self.bearer()))
            return
        if self.path not in ("/v1/register", "/v1/login"):
            self.send_json(404, {"error": "not_found"})
            return
        # Bounded global credential attempts for this local-only service.
        current = time.monotonic()
        self.server.attempts = [x for x in self.server.attempts if current - x < 60]
        if len(self.server.attempts) >= 20:
            self.send_json(429, {"error": "try_later"})
            return
        self.server.attempts.append(current)
        try:
            self.send_json(*self.server.accounts.authenticate(self.read_json(), self.path == "/v1/register"))
        except (ValueError, UnicodeError, TimeoutError):
            self.send_json(400, {"error": "invalid_credentials"})
        except sqlite3.Error:
            self.send_json(503, {"error": "unavailable"})


def make_server(path, port=0):
    server = HTTPServer(("127.0.0.1", port), Handler)
    server.accounts = Accounts(path)
    server.attempts = []
    return server


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--db", required=True, type=Path, help="Dedicated test SQLite database")
    parser.add_argument("--port", type=int, default=8765)
    args = parser.parse_args()
    args.db.parent.mkdir(parents=True, exist_ok=True)
    # This database is isolated from Focuselle's normal activity/sessions storage.
    os.umask(0o077)
    with make_server(args.db, args.port) as httpd:
        print(f"Focuselle TEST account service: http://127.0.0.1:{httpd.server_port}", flush=True)
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            pass
        finally:
            httpd.accounts.db.close()

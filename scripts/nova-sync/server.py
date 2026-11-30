"""Private NOVA profile synchronization API. Serve exclusively behind HTTPS."""

import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import threading
import time
from contextlib import closing
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

LIMIT = 512 * 1024
USERNAME = re.compile(r"[a-z0-9][a-z0-9_.-]{2,31}", re.ASCII)
DIGEST = re.compile(r"[a-f0-9]{64}")
DEVICE = re.compile(r"[a-f0-9]{32}")
DB = Path(os.environ.get("STATE_DIRECTORY", ".")).joinpath("profiles.sqlite3")
AUTH_SLOTS = threading.BoundedSemaphore(2)
REQUEST_SLOTS = threading.BoundedSemaphore(16)


class ApiError(Exception):
    def __init__(self, status):
        self.status = status


def database():
    connection = sqlite3.connect(DB, timeout=8)
    connection.execute("PRAGMA foreign_keys=ON")
    return connection


def initialize():
    with closing(database()) as db:
        db.execute("PRAGMA journal_mode=WAL")
        db.executescript("""
            CREATE TABLE IF NOT EXISTS accounts (
                code TEXT PRIMARY KEY, username TEXT UNIQUE NOT NULL,
                salt BLOB NOT NULL, password_hash BLOB NOT NULL,
                snapshot TEXT NOT NULL DEFAULT '{}'
            );
            CREATE TABLE IF NOT EXISTS sessions (
                token_hash TEXT PRIMARY KEY, account TEXT NOT NULL
                    REFERENCES accounts(code) ON DELETE CASCADE,
                expires INTEGER NOT NULL
            );
            CREATE INDEX IF NOT EXISTS sessions_expiry ON sessions(expires);
        """)


def encode(data):
    return json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode()


def token_hash(token):
    return hashlib.sha256(token.encode()).hexdigest()


def password_hash(password, salt):
    return hashlib.scrypt(password.encode(), salt=salt, n=32768, r=8, p=1,
                          maxmem=64 * 1024 * 1024)


def authenticate(db, data, create):
    name, password = data.get("username"), data.get("password")
    if not isinstance(name, str) or not isinstance(password, str):
        raise ApiError(400)
    name = name.strip().lower()
    if not USERNAME.fullmatch(name) or not 8 <= len(password) <= 128:
        raise ApiError(400)
    if not AUTH_SLOTS.acquire(blocking=False):
        raise ApiError(429)
    try:
        account = db.execute(
            "SELECT code, salt, password_hash FROM accounts WHERE username=?", (name,)
        ).fetchone()
        if create and account is not None:
            raise ApiError(409)
        salt = account[1] if account else secrets.token_bytes(16)
        digest = password_hash(password, salt)
        if create:
            code = secrets.token_hex(16)
            try:
                db.execute("INSERT INTO accounts(code, username, salt, password_hash) "
                           "VALUES (?, ?, ?, ?)", (code, name, salt, digest))
            except sqlite3.IntegrityError as error:
                raise ApiError(409) from error
        elif account and hmac.compare_digest(account[2], digest):
            code = account[0]
        else:
            raise ApiError(401)
        token = secrets.token_hex(32)
        now = int(time.time())
        db.execute("DELETE FROM sessions WHERE expires<=?", (now,))
        db.execute("INSERT INTO sessions VALUES (?, ?, ?)",
                   (token_hash(token), code, now + 90 * 86400))
        return {"code": code, "token": token}
    finally:
        AUTH_SLOTS.release()


def timestamp(value):
    if not isinstance(value, str) or len(value) > 40:
        return None
    try:
        date = datetime.fromisoformat(value.replace("Z", "+00:00"))
        if date.tzinfo is not None and 0 < date.timestamp() <= time.time() + 300:
            return date.timestamp()
    except (ValueError, OSError, OverflowError):
        pass
    return None


def merge(previous, incoming):
    profile = previous.get("profile")
    next_profile = incoming.get("profile")
    if isinstance(next_profile, dict) and isinstance(next_profile.get("data"), dict):
        updated = timestamp(next_profile.get("updatedAt"))
        if updated and (profile is None or updated >= (timestamp(profile["updatedAt"]) or 0)):
            profile = next_profile
    entries = previous.get("entries", {})
    incoming_entries = incoming.get("entries")
    if not isinstance(incoming_entries, dict) or len(incoming_entries) > 600:
        raise ApiError(400)
    for key, entry in incoming_entries.items():
        if not DIGEST.fullmatch(key) or not isinstance(entry, dict):
            continue
        updated = timestamp(entry.get("lastWatched"))
        if updated is None or len(encode(entry)) > 512:
            continue
        before = entries.get(key)
        if before is None or (updated, entry.get("reset") is True) >= (
            timestamp(before["lastWatched"]) or 0, before.get("reset") is True
        ):
            entries[key] = entry
    ordered = sorted(entries, key=lambda key: timestamp(entries[key]["lastWatched"]) or 0,
                     reverse=True)[:600]
    snapshot = {"entries": {}}
    if profile is not None:
        snapshot["profile"] = profile
    remaining = LIMIT - 64 - len(encode(snapshot))
    if remaining < 0:
        raise ApiError(413)
    for key in ordered:
        remaining -= len(key) + len(encode(entries[key])) + 4
        if remaining < 0:
            break
        snapshot["entries"][key] = entries[key]
    return snapshot


def dispatch(path, data, authorization):
    with closing(database()) as db, db:
        if path in ("/register", "/login"):
            return authenticate(db, data, path == "/register")
        if path not in ("/read", "/write", "/logout"):
            raise ApiError(404)
        token = authorization.removeprefix("Bearer ")
        if authorization == token or not DIGEST.fullmatch(token):
            raise ApiError(401)
        digest = token_hash(token)
        if path != "/read":
            db.execute("BEGIN IMMEDIATE")
        account = db.execute(
            "SELECT account FROM sessions WHERE token_hash=? AND expires>?",
            (digest, int(time.time())),
        ).fetchone()
        if account is None:
            raise ApiError(401)
        if path == "/logout":
            db.execute("DELETE FROM sessions WHERE token_hash=?", (digest,))
            return {}
        snapshot = json.loads(db.execute(
            "SELECT snapshot FROM accounts WHERE code=?", account
        ).fetchone()[0])
        if path == "/read":
            return {"snapshots": [snapshot] if snapshot else []}
        device, incoming = data.get("device"), data.get("snapshot")
        if not isinstance(device, str) or not DEVICE.fullmatch(device) or not isinstance(incoming, dict):
            raise ApiError(400)
        updated = merge(snapshot, incoming)
        db.execute("UPDATE accounts SET snapshot=? WHERE code=?",
                   (encode(updated).decode(), account[0]))
        return {}


class Handler(BaseHTTPRequestHandler):
    def setup(self):
        self.request.settimeout(10)
        super().setup()

    def log_message(self, *_):
        pass

    def reply(self, status, data):
        payload = encode(data)
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(payload)

    def do_POST(self):
        try:
            size = int(self.headers.get("Content-Length", "0"))
            limit = LIMIT if self.path == "/write" else 2048
            if not 0 < size <= limit:
                raise ApiError(413)
            data = json.loads(self.rfile.read(size))
            if not isinstance(data, dict):
                raise ApiError(400)
            result = dispatch(self.path, data, self.headers.get("Authorization", ""))
            self.reply(200, result)
        except ApiError as error:
            self.reply(error.status, {})
        except (ValueError, UnicodeError, RecursionError):
            self.reply(400, {})
        except sqlite3.OperationalError:
            self.reply(503, {})
        except (TimeoutError, ConnectionError):
            pass


class Server(ThreadingHTTPServer):
    def process_request(self, request, address):
        if not REQUEST_SLOTS.acquire(blocking=False):
            self.shutdown_request(request)
            return
        super().process_request(request, address)

    def process_request_thread(self, request, address):
        try:
            super().process_request_thread(request, address)
        finally:
            REQUEST_SLOTS.release()


if __name__ == "__main__":
    initialize()
    Server(("127.0.0.1", 9085), Handler).serve_forever()

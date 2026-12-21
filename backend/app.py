#!/usr/bin/env python3
"""Mohalla API - milestone 1 backend.

Standard library only (http.server + sqlite3) so it runs on the existing Oracle
VM with no extra packages.

Auth model: phone + password. Passwords are hashed with PBKDF2-HMAC-SHA256
(200k iterations, per-user random salt). Sessions are random bearer tokens; the
database stores only the SHA-256 of each token, so a database leak does not
hand out working sessions.

Roles: shop, rider, customer. One account per phone number.
"""

import hashlib
import hmac
import json
import os
import re
import secrets
import sqlite3
import sys
import threading
import time
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

DB_PATH = os.environ.get("MOHALLA_DB", "/opt/mohalla/data/mohalla.db")
HOST = os.environ.get("MOHALLA_HOST", "127.0.0.1")
PORT = int(os.environ.get("MOHALLA_PORT", "8098"))
MAX_BODY_BYTES = 16 * 1024
PBKDF2_ROUNDS = 200_000
TOKEN_TTL_DAYS = 30
MAX_ACCOUNTS = 500  # hard stop so a public endpoint cannot be used to fill the disk
VERSION = "0.1.0"

ROLES = {"shop", "rider", "customer"}

SCHEMA = """
CREATE TABLE IF NOT EXISTS users (
    id            INTEGER PRIMARY KEY AUTOINCREMENT,
    role          TEXT NOT NULL CHECK (role IN ('shop', 'rider', 'customer')),
    name          TEXT NOT NULL,
    phone         TEXT NOT NULL UNIQUE,
    shop_name     TEXT,
    address       TEXT,
    password_hash TEXT NOT NULL,
    password_salt TEXT NOT NULL,
    created_at    TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS tokens (
    token_hash TEXT PRIMARY KEY,
    user_id    INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    created_at TEXT NOT NULL,
    expires_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS products (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    shop_id    INTEGER NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name       TEXT NOT NULL,
    price_paise INTEGER NOT NULL,
    stock      INTEGER NOT NULL DEFAULT 0,
    created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS orders (
    id          INTEGER PRIMARY KEY AUTOINCREMENT,
    customer_id INTEGER NOT NULL REFERENCES users(id),
    shop_id     INTEGER NOT NULL REFERENCES users(id),
    status      TEXT NOT NULL,
    total_paise INTEGER NOT NULL,
    created_at  TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_products_shop ON products(shop_id);
CREATE INDEX IF NOT EXISTS idx_orders_status ON orders(status);
"""

_db_lock = threading.Lock()


def now_iso():
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def connect():
    conn = sqlite3.connect(DB_PATH, timeout=10)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    return conn


def init_db():
    os.makedirs(os.path.dirname(DB_PATH) or ".", exist_ok=True)
    conn = connect()
    try:
        conn.execute("PRAGMA journal_mode = WAL")
        conn.executescript(SCHEMA)
        conn.commit()
    finally:
        conn.close()


# --------------------------------------------------------------------------
# passwords and tokens
# --------------------------------------------------------------------------

def hash_password(password, salt=None):
    salt = salt or secrets.token_hex(16)
    digest = hashlib.pbkdf2_hmac(
        "sha256", password.encode("utf-8"), bytes.fromhex(salt), PBKDF2_ROUNDS
    )
    return digest.hex(), salt


def check_password(password, stored_hash, salt):
    candidate, _ = hash_password(password, salt)
    return hmac.compare_digest(candidate, stored_hash)


def token_hash(token):
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def issue_token(conn, user_id):
    token = secrets.token_urlsafe(32)
    expires = (datetime.now(timezone.utc) + timedelta(days=TOKEN_TTL_DAYS)).replace(
        microsecond=0
    ).isoformat()
    conn.execute(
        "INSERT INTO tokens (token_hash, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)",
        (token_hash(token), user_id, now_iso(), expires),
    )
    conn.commit()
    return token, expires


# --------------------------------------------------------------------------
# validation
# --------------------------------------------------------------------------

PHONE_RE = re.compile(r"^\+?[0-9]{10,15}$")


class ApiError(Exception):
    def __init__(self, status, code, message):
        super().__init__(message)
        self.status = status
        self.code = code
        self.message = message


def clean_text(value, field, min_len, max_len, required=True):
    if value is None:
        if required:
            raise ApiError(400, "missing_field", f"{field} is required")
        return None
    if not isinstance(value, str):
        raise ApiError(400, "invalid_field", f"{field} must be text")
    value = " ".join(value.split())
    if required and not value:
        raise ApiError(400, "missing_field", f"{field} is required")
    if value and not (min_len <= len(value) <= max_len):
        raise ApiError(400, "invalid_field", f"{field} must be {min_len}-{max_len} characters")
    return value or None


def clean_phone(value):
    if not isinstance(value, str):
        raise ApiError(400, "invalid_phone", "phone must be text")
    phone = re.sub(r"[\s\-()]", "", value)
    if not PHONE_RE.match(phone):
        raise ApiError(400, "invalid_phone", "phone must be 10-15 digits, optionally starting with +")
    return phone


def clean_password(value):
    if not isinstance(value, str):
        raise ApiError(400, "invalid_password", "password must be text")
    if not (8 <= len(value) <= 128):
        raise ApiError(400, "invalid_password", "password must be 8-128 characters")
    return value


def public_user(row):
    return {
        "id": row["id"],
        "role": row["role"],
        "name": row["name"],
        "phone": row["phone"],
        "shop_name": row["shop_name"],
        "address": row["address"],
        "created_at": row["created_at"],
    }


# --------------------------------------------------------------------------
# rate limiting (in memory, per IP)
# --------------------------------------------------------------------------

_rate_lock = threading.Lock()
_rate_state = {}


def rate_ok(ip, bucket, limit, window_seconds):
    """Sliding window counter. Returns False when the caller is over the limit."""
    now = time.time()
    key = (ip, bucket)
    with _rate_lock:
        hits = [t for t in _rate_state.get(key, []) if now - t < window_seconds]
        if len(hits) >= limit:
            _rate_state[key] = hits
            return False
        hits.append(now)
        _rate_state[key] = hits
        if len(_rate_state) > 5000:  # keep the dict from growing without bound
            for k in [k for k, v in _rate_state.items() if not v or now - v[-1] > 3600]:
                _rate_state.pop(k, None)
    return True


# --------------------------------------------------------------------------
# handlers
# --------------------------------------------------------------------------

def handle_health(ctx):
    conn = connect()
    try:
        users = conn.execute("SELECT COUNT(*) AS n FROM users").fetchone()["n"]
    finally:
        conn.close()
    return 200, {
        "ok": True,
        "service": "mohalla-api",
        "version": VERSION,
        "accounts": users,
        "registration_open": users < MAX_ACCOUNTS,
        "time": now_iso(),
    }


def handle_register(ctx):
    body = ctx["body"]
    role = body.get("role")
    if role not in ROLES:
        raise ApiError(400, "invalid_role", "role must be one of shop, rider, customer")
    name = clean_text(body.get("name"), "name", 2, 80)
    phone = clean_phone(body.get("phone"))
    password = clean_password(body.get("password"))
    shop_name = clean_text(body.get("shop_name"), "shop_name", 2, 80, required=(role == "shop"))
    address = clean_text(body.get("address"), "address", 2, 200, required=False)
    if role == "shop" and not shop_name:
        raise ApiError(400, "missing_field", "shop_name is required for a shop account")

    pw_hash, salt = hash_password(password)
    conn = connect()
    try:
        total = conn.execute("SELECT COUNT(*) AS n FROM users").fetchone()["n"]
        if total >= MAX_ACCOUNTS:
            raise ApiError(503, "registration_closed", "this demo has reached its account limit")
        exists = conn.execute("SELECT id FROM users WHERE phone = ?", (phone,)).fetchone()
        if exists:
            raise ApiError(409, "phone_taken", "an account with this phone number already exists")
        cur = conn.execute(
            "INSERT INTO users (role, name, phone, shop_name, address, password_hash, password_salt, created_at)"
            " VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
            (role, name, phone, shop_name, address, pw_hash, salt, now_iso()),
        )
        user_id = cur.lastrowid
        conn.commit()
        token, expires = issue_token(conn, user_id)
        row = conn.execute("SELECT * FROM users WHERE id = ?", (user_id,)).fetchone()
    finally:
        conn.close()
    return 201, {"token": token, "expires_at": expires, "user": public_user(row)}


def handle_login(ctx):
    body = ctx["body"]
    phone = clean_phone(body.get("phone"))
    password = body.get("password")
    if not isinstance(password, str) or not password:
        raise ApiError(400, "missing_field", "password is required")
    conn = connect()
    try:
        row = conn.execute("SELECT * FROM users WHERE phone = ?", (phone,)).fetchone()
        if row is None or not check_password(password, row["password_hash"], row["password_salt"]):
            raise ApiError(401, "bad_credentials", "phone number or password is wrong")
        token, expires = issue_token(conn, row["id"])
    finally:
        conn.close()
    return 200, {"token": token, "expires_at": expires, "user": public_user(row)}


def handle_me(ctx):
    return 200, {"user": public_user(ctx["user"])}


def handle_logout(ctx):
    conn = connect()
    try:
        conn.execute("DELETE FROM tokens WHERE token_hash = ?", (token_hash(ctx["token"]),))
        conn.commit()
    finally:
        conn.close()
    return 200, {"ok": True}


def require_role(ctx, role):
    if ctx["user"]["role"] != role:
        raise ApiError(403, "wrong_role", f"this endpoint is for {role} accounts")


def handle_shop_products(ctx):
    require_role(ctx, "shop")
    conn = connect()
    try:
        rows = conn.execute(
            "SELECT id, name, price_paise, stock, created_at FROM products WHERE shop_id = ? ORDER BY id",
            (ctx["user"]["id"],),
        ).fetchall()
    finally:
        conn.close()
    return 200, {"products": [dict(r) for r in rows]}


def handle_shop_add_product(ctx):
    require_role(ctx, "shop")
    body = ctx["body"]
    name = clean_text(body.get("name"), "name", 1, 80)
    price = body.get("price_paise", body.get("price"))
    if isinstance(price, float) and price.is_integer():
        price = int(price)
    if not isinstance(price, int) or isinstance(price, bool) or price < 0 or price > 100_000_000:
        raise ApiError(400, "invalid_price", "price_paise must be a whole number of paise (0 or more)")
    stock = body.get("stock", 0)
    if not isinstance(stock, int) or isinstance(stock, bool) or stock < 0 or stock > 1_000_000:
        raise ApiError(400, "invalid_stock", "stock must be a whole number (0 or more)")
    conn = connect()
    try:
        cur = conn.execute(
            "INSERT INTO products (shop_id, name, price_paise, stock, created_at) VALUES (?, ?, ?, ?, ?)",
            (ctx["user"]["id"], name, price, stock, now_iso()),
        )
        conn.commit()
        row = conn.execute(
            "SELECT id, name, price_paise, stock, created_at FROM products WHERE id = ?",
            (cur.lastrowid,),
        ).fetchone()
    finally:
        conn.close()
    return 201, {"product": dict(row)}


def handle_shops(ctx):
    require_role(ctx, "customer")
    conn = connect()
    try:
        rows = conn.execute(
            "SELECT u.id, u.shop_name, u.name, u.address, COUNT(p.id) AS product_count"
            " FROM users u LEFT JOIN products p ON p.shop_id = u.id"
            " WHERE u.role = 'shop' GROUP BY u.id ORDER BY u.shop_name",
        ).fetchall()
    finally:
        conn.close()
    return 200, {"shops": [dict(r) for r in rows]}


def handle_catalog(ctx):
    require_role(ctx, "customer")
    raw = ctx["query"].get("shop_id", [""])[0]
    try:
        shop_id = int(raw)
    except ValueError:
        raise ApiError(400, "invalid_shop_id", "shop_id must be a number")
    conn = connect()
    try:
        shop = conn.execute(
            "SELECT id, shop_name, name, address FROM users WHERE id = ? AND role = 'shop'", (shop_id,)
        ).fetchone()
        if shop is None:
            raise ApiError(404, "shop_not_found", "no shop with that id")
        rows = conn.execute(
            "SELECT id, name, price_paise, stock FROM products WHERE shop_id = ? ORDER BY name",
            (shop_id,),
        ).fetchall()
    finally:
        conn.close()
    return 200, {"shop": dict(shop), "products": [dict(r) for r in rows]}


def handle_orders(ctx):
    """Rider delivery list. Real rows from the orders table; empty in milestone 1."""
    require_role(ctx, "rider")
    conn = connect()
    try:
        rows = conn.execute(
            "SELECT o.id, o.status, o.total_paise, o.created_at,"
            " s.shop_name, s.address AS shop_address, c.name AS customer_name"
            " FROM orders o JOIN users s ON s.id = o.shop_id JOIN users c ON c.id = o.customer_id"
            " WHERE o.status IN ('ready', 'assigned') ORDER BY o.id DESC LIMIT 100",
        ).fetchall()
    finally:
        conn.close()
    return 200, {"orders": [dict(r) for r in rows]}


ROUTES = {
    ("GET", "/api/health"): (handle_health, False, "general"),
    ("POST", "/api/auth/register"): (handle_register, False, "auth"),
    ("POST", "/api/auth/login"): (handle_login, False, "auth"),
    ("POST", "/api/auth/logout"): (handle_logout, True, "general"),
    ("GET", "/api/me"): (handle_me, True, "general"),
    ("GET", "/api/shop/products"): (handle_shop_products, True, "general"),
    ("POST", "/api/shop/products"): (handle_shop_add_product, True, "general"),
    ("GET", "/api/shops"): (handle_shops, True, "general"),
    ("GET", "/api/catalog"): (handle_catalog, True, "general"),
    ("GET", "/api/orders"): (handle_orders, True, "general"),
}


# --------------------------------------------------------------------------
# HTTP plumbing
# --------------------------------------------------------------------------

class Handler(BaseHTTPRequestHandler):
    server_version = "mohalla-api/" + VERSION
    sys_version = ""
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):
        sys.stderr.write("%s %s\n" % (now_iso(), fmt % args))

    # -- helpers ----------------------------------------------------------
    def _client_ip(self):
        forwarded = self.headers.get("X-Forwarded-For", "")
        if forwarded:
            return forwarded.split(",")[0].strip()
        return self.client_address[0]

    def _send(self, status, payload):
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def _read_body(self):
        length = self.headers.get("Content-Length")
        if not length:
            return {}
        try:
            length = int(length)
        except ValueError:
            raise ApiError(400, "bad_request", "invalid Content-Length")
        if length <= 0:
            return {}
        if length > MAX_BODY_BYTES:
            raise ApiError(413, "body_too_large", "request body is too large")
        raw = self.rfile.read(length)
        if not raw:
            return {}
        try:
            parsed = json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            raise ApiError(400, "bad_json", "request body must be valid JSON")
        if not isinstance(parsed, dict):
            raise ApiError(400, "bad_json", "request body must be a JSON object")
        return parsed

    def _authenticate(self, conn):
        header = self.headers.get("Authorization", "")
        if not header.startswith("Bearer "):
            raise ApiError(401, "missing_token", "sign in first")
        token = header[7:].strip()
        if not token:
            raise ApiError(401, "missing_token", "sign in first")
        row = conn.execute(
            "SELECT u.*, t.expires_at FROM tokens t JOIN users u ON u.id = t.user_id"
            " WHERE t.token_hash = ?",
            (token_hash(token),),
        ).fetchone()
        if row is None:
            raise ApiError(401, "invalid_token", "your session is not valid, sign in again")
        if row["expires_at"] < now_iso():
            raise ApiError(401, "expired_token", "your session expired, sign in again")
        return row, token

    def _dispatch(self, method):
        parsed = urlparse(self.path)
        path = parsed.path.rstrip("/") or "/"
        entry = ROUTES.get((method, path))
        if entry is None:
            # Unknown path, or known path with the wrong method.
            known = any(k[1] == path for k in ROUTES)
            if known:
                raise ApiError(405, "method_not_allowed", f"{method} is not allowed here")
            raise ApiError(404, "not_found", "no such endpoint")

        fn, needs_auth, bucket = entry
        ip = self._client_ip()
        limit, window = (30, 600) if bucket == "auth" else (300, 600)
        if not rate_ok(ip, bucket, limit, window):
            raise ApiError(429, "rate_limited", "too many requests, wait a minute")

        ctx = {"query": parse_qs(parsed.query), "ip": ip, "body": {}, "user": None, "token": None}
        if method == "POST":
            ctx["body"] = self._read_body()
        if needs_auth:
            conn = connect()
            try:
                ctx["user"], ctx["token"] = self._authenticate(conn)
            finally:
                conn.close()
        status, payload = fn(ctx)
        self._send(status, payload)

    def _handle(self, method):
        try:
            self._dispatch(method)
        except ApiError as err:
            self._send(err.status, {"error": err.code, "message": err.message})
        except BrokenPipeError:
            pass
        except Exception as err:  # noqa: BLE001 - never leak internals to the client
            sys.stderr.write("%s unhandled: %r\n" % (now_iso(), err))
            self._send(500, {"error": "server_error", "message": "something went wrong"})

    def do_GET(self):
        self._handle("GET")

    def do_POST(self):
        self._handle("POST")


def make_server(host=HOST, port=PORT):
    return ThreadingHTTPServer((host, port), Handler)


def main():
    init_db()
    server = make_server()
    sys.stderr.write(
        "%s mohalla-api %s listening on http://%s:%d db=%s\n"
        % (now_iso(), VERSION, HOST, PORT, DB_PATH)
    )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()

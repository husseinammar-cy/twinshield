#!/usr/bin/env python3
"""portal.py - the lab company web portal (runs in the dmz namespace, port 8080).

Features: PBKDF2 passwords, lockout, TOTP, roles. A good login asks the fw helper
to add the client IP to its role's nftables set; logout asks to remove it.
Contains ONE deliberate lab weakness: SQL injection in /search (for Stage 5/6).

Usage: python3 portal.py --root /srv/corp --helper /run/selfheal/helper.sock
"""
import argparse
import http.server
import json
import secrets
import socket
import sqlite3
import time
import urllib.parse

from labauth import verify_password, verify_totp

LOCK_AFTER = 5          # failed logins before the account is locked
LOCK_SECONDS = 300      # how long the lock lasts
SESSIONS = {}           # cookie token -> {"user", "role", "ip"}


def ask_helper(request):
    """Send one JSON request to the fw helper (unix socket) and return its reply."""
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
            s.settimeout(5)
            s.connect(ARGS.helper)
            s.sendall((json.dumps(request) + "\n").encode())
            return json.loads(s.makefile().readline())
    except (OSError, ValueError) as e:
        return {"ok": False, "error": f"helper unreachable: {e}"}


class Portal(http.server.BaseHTTPRequestHandler):

    def reply(self, code, text, cookie=None):
        body = (text + "\n").encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        if cookie:
            self.send_header("Set-Cookie", f"sid={cookie}; HttpOnly")
        self.end_headers()
        self.wfile.write(body)

    def session(self):
        for part in self.headers.get("Cookie", "").split(";"):
            name, _, value = part.strip().partition("=")
            if name == "sid" and value in SESSIONS:
                return value, SESSIONS[value]
        return None, None

    def db(self):
        return sqlite3.connect(f"{ARGS.root}/portal/portal.db")

    # ---------------- GET ----------------
    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        if url.path == "/":
            _, s = self.session()
            who = f"logged in as {s['user']} ({s['role']})" if s else "not logged in"
            self.reply(200, f"SelfHeal-Net portal - {who}\nPOST /login user,password,otp | POST /logout | GET /search?q=")
        elif url.path == "/health":
            self.reply(200, "ok")
        elif url.path == "/search":
            q = urllib.parse.parse_qs(url.query).get("q", [""])[0]
            # !!! LAB WEAKNESS ON PURPOSE: user input is pasted into the SQL text.
            # The safe version is:  db.execute("... LIKE ?", (f"%{q}%",))
            sql = "SELECT name, title FROM directory WHERE name LIKE '%" + q + "%'"
            try:
                rows = self.db().execute(sql).fetchall()
            except sqlite3.Error as e:
                self.reply(500, f"db error: {e}")
                return
            self.reply(200, "\n".join(f"{a} | {b}" for a, b in rows) or "no results")
        else:
            self.reply(404, "not found")

    # ---------------- POST ----------------
    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        form = urllib.parse.parse_qs(self.rfile.read(length).decode())
        field = lambda k: form.get(k, [""])[0]
        ip = self.client_address[0]

        if self.path == "/login":
            self.login(field("user"), field("password"), field("otp"), ip)
        elif self.path == "/logout":
            token, s = self.session()
            if not s:
                self.reply(401, "not logged in")
                return
            del SESSIONS[token]
            # Reply FIRST: the helper also deletes conntrack entries of this IP,
            # and that includes THIS http connection (the reply would be lost).
            self.reply(200, "logged out; network access removed")
            self.wfile.flush()
            ask_helper({"op": "del", "ip": s["ip"]})
        else:
            self.reply(404, "not found")

    def login(self, user, password, otp, ip):
        db = self.db()
        row = db.execute("SELECT role, salt, pw_hash, totp_secret, fails, locked_until "
                         "FROM users WHERE username = ?", (user,)).fetchone()   # safe: uses ?
        if not row:
            self.reply(401, "bad login")
            return
        role, salt, pw_hash, totp_secret, fails, locked_until = row
        if locked_until > time.time():
            self.reply(423, f"account locked for {int(locked_until - time.time())} s")
            return
        good = verify_password(password, salt, pw_hash)
        if good and totp_secret:                      # TOTP only if the user enrolled
            good = verify_totp(totp_secret, otp)
        if not good:
            fails += 1
            lock = time.time() + LOCK_SECONDS if fails >= LOCK_AFTER else 0
            db.execute("UPDATE users SET fails = ?, locked_until = ? WHERE username = ?",
                       (0 if lock else fails, lock, user))
            db.commit()
            self.reply(423 if lock else 401, "account locked" if lock else "bad login")
            return
        db.execute("UPDATE users SET fails = 0 WHERE username = ?", (user,))
        db.commit()
        token = secrets.token_hex(16)
        SESSIONS[token] = {"user": user, "role": role, "ip": ip}
        r = ask_helper({"op": "add", "ip": ip, "role": role})
        net = "granted" if r.get("ok") else f"refused ({r.get('error')})"
        self.reply(200, f"OK user={user} role={role} network={net}", cookie=token)

    def log_message(self, fmt, *args):                # one line per request in the log
        print(f"{self.client_address[0]} {fmt % args}", flush=True)


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--root", required=True)
    p.add_argument("--helper", required=True)
    p.add_argument("--bind", default="10.0.20.10")
    p.add_argument("--port", type=int, default=8080)
    ARGS = p.parse_args()
    try:
        srv = http.server.ThreadingHTTPServer((ARGS.bind, ARGS.port), Portal)
    except OSError as e:
        print(f"portal: cannot bind {ARGS.bind}:{ARGS.port}: {e}", flush=True)
        raise
    print(f"portal: listening on {ARGS.bind}:{ARGS.port} root={ARGS.root}", flush=True)
    srv.serve_forever()

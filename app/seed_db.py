#!/usr/bin/env python3
"""seed_db.py - create the lab databases from seed_users.json (FAKE data).
Usage: python3 seed_db.py <data-root>      e.g. /srv/corp
Creates:
  <root>/portal/portal.db         users (PBKDF2 hashes, TOTP) + staff directory
  <root>/db/finance.db            finance summary for the database service
  <root>/servers/admin_users.json password hashes for the admin shell
"""
import json
import os
import sqlite3
import sys

from labauth import hash_password

root = sys.argv[1]
seed = json.load(open(os.path.join(os.path.dirname(__file__), "seed_users.json")))
users = {u["username"]: u for u in seed["portal_users"]}

# 1) Portal database
os.makedirs(f"{root}/portal", exist_ok=True)
db = sqlite3.connect(f"{root}/portal/portal.db")
db.executescript("""
    DROP TABLE IF EXISTS users;
    DROP TABLE IF EXISTS directory;
    CREATE TABLE users (username TEXT PRIMARY KEY, role TEXT, salt TEXT, pw_hash TEXT,
                        totp_secret TEXT, fails INTEGER DEFAULT 0, locked_until REAL DEFAULT 0);
    CREATE TABLE directory (name TEXT, title TEXT);
""")
for u in users.values():
    salt, h = hash_password(u["password"])
    db.execute("INSERT INTO users (username, role, salt, pw_hash, totp_secret) VALUES (?,?,?,?,?)",
               (u["username"], u["role"], salt, h, u["totp"]))
db.executemany("INSERT INTO directory VALUES (?,?)", seed["directory"])
db.commit()

# 2) Finance database (servers zone)
os.makedirs(f"{root}/db", exist_ok=True)
fdb = sqlite3.connect(f"{root}/db/finance.db")
fdb.executescript("DROP TABLE IF EXISTS summary; CREATE TABLE summary (quarter TEXT, total INTEGER);")
fdb.executemany("INSERT INTO summary VALUES (?,?)", seed["finance_summary"])
fdb.commit()

# 3) Admin shell accounts: SAME passwords as the portal (password reuse = a lab weakness)
os.makedirs(f"{root}/servers", exist_ok=True)
admin = {}
for name, info in seed["admin_shell_users"].items():
    salt, h = hash_password(users[name]["password"])
    admin[name] = {"salt": salt, "hash": h, "unix_user": info["unix_user"]}
json.dump(admin, open(f"{root}/servers/admin_users.json", "w"), indent=1)

print(f"seeded {root}: {len(users)} portal users, {len(admin)} admin-shell users")

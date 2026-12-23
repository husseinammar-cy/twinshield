#!/usr/bin/env python3
"""helper.py - the ONLY way the portal can touch the firewall.
Runs as root inside a fw namespace and listens on a unix socket.

It accepts exactly two requests (one JSON line each):
  {"op": "add", "ip": "10.0.10.11", "role": "hr"}
  {"op": "del", "ip": "10.0.10.11"}
Rules it enforces (the portal cannot change them):
  - ip must be a client address inside 10.0.10.0/24 (not .0, .1 or .255)
  - role must be one of the fixed list below
  - the timeout is chosen HERE (any timeout sent by the portal is ignored)
  - one role per IP: "add" first removes the IP from the other role sets
  - "del" removes the IP from all role sets AND deletes its conntrack entries
Every request is written to the log, with the caller's uid (SO_PEERCRED).

Usage: python3 helper.py --socket /run/selfheal/helper.sock --log /srv/corp/log/helper.log
"""
import argparse
import grp
import ipaddress
import json
import os
import socket
import struct
import subprocess
import time

USERS_NET = ipaddress.ip_network("10.0.10.0/24")
NOT_CLIENTS = {"10.0.10.0", "10.0.10.1", "10.0.10.255"}     # network, gateway, broadcast
ROLE_SETS = {"hr": "role_hr", "finance": "role_finance", "it": "role_it"}
TIMEOUT = "15m"                                               # decided by the helper only


def nft(*args):
    """Run one nft command (we are already inside the fw namespace)."""
    return subprocess.run(["nft", *args], capture_output=True, text=True)


def handle(req):
    op, ip = req.get("op"), str(req.get("ip", ""))
    try:
        addr = ipaddress.ip_address(ip)
    except ValueError:
        return {"ok": False, "error": "bad ip"}
    if addr not in USERS_NET or ip in NOT_CLIENTS:
        return {"ok": False, "error": "ip not in users zone 10.0.10.0/24"}

    if op == "add":
        role = req.get("role")
        if role not in ROLE_SETS:
            return {"ok": False, "error": "unknown role"}
        for s in ROLE_SETS.values():                         # one role per IP
            nft("delete", "element", "inet", "lab_base", s, "{ " + ip + " }")
        r = nft("add", "element", "inet", "lab_base", ROLE_SETS[role],
                "{ " + ip + " timeout " + TIMEOUT + " }")
        return {"ok": r.returncode == 0, "error": r.stderr.strip(), "timeout": TIMEOUT}

    if op == "del":
        for s in ROLE_SETS.values():
            nft("delete", "element", "inet", "lab_base", s, "{ " + ip + " }")
        # Cut connections that are already open (set delete alone does not do that).
        subprocess.run(["conntrack", "-D", "-s", ip], capture_output=True)
        subprocess.run(["conntrack", "-D", "-d", ip], capture_output=True)
        return {"ok": True}

    return {"ok": False, "error": "unknown op"}


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--socket", required=True)
    p.add_argument("--log", required=True)
    p.add_argument("--group", default="lab_portal")   # who may connect (besides root)
    a = p.parse_args()

    if os.path.exists(a.socket):
        os.unlink(a.socket)
    srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    srv.bind(a.socket)
    try:                                              # rw for root + the portal group only
        os.chown(a.socket, 0, grp.getgrnam(a.group).gr_gid)
    except (KeyError, PermissionError, OSError) as e:
        # KeyError: group not created yet. OSError/EINVAL: unmapped gid (test sandbox).
        # Either way root can still connect (chmod 660 below); fall back to root-only.
        print(f"note: group {a.group} not usable ({e}), socket is root-only")
    os.chmod(a.socket, 0o660)
    srv.listen(5)
    log = open(a.log, "a", buffering=1)
    print(f"helper listening on {a.socket}", flush=True)

    while True:
        conn, _ = srv.accept()
        with conn:
            conn.settimeout(5)
            # SO_PEERCRED = the kernel tells us pid, uid, gid of the caller
            pid, uid, gid = struct.unpack("3i", conn.getsockopt(
                socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i")))
            try:
                req = json.loads(conn.makefile().readline())
                res = handle(req) if isinstance(req, dict) else {"ok": False, "error": "not an object"}
            except (ValueError, OSError):
                req, res = "<unreadable>", {"ok": False, "error": "bad request"}
            log.write(f"{time.strftime('%F %T')} uid={uid} req={json.dumps(req)} res={json.dumps(res)}\n")
            try:
                conn.sendall((json.dumps(res) + "\n").encode())
            except OSError:
                pass


if __name__ == "__main__":
    main()

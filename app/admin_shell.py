#!/usr/bin/env python3
"""admin_shell.py - a tiny remote admin service in the servers zone (port 2222).
It is NOT a real shell. Commands, one per line:
  LOGIN <user> <password>   check PBKDF2 hash in <root>/servers/admin_users.json
  WHOAMI                    print the local Linux user of this session
  READ <path>               read a file AS that Linux user (setpriv), only under <root>
  QUIT
Because files are read as the mapped lab_ user, Linux permissions and ACLs decide
what can be read. An excessive ACL therefore leaks data here (Stage 5 attack path).

Runs as root (needed for setpriv). Usage: python3 admin_shell.py --root /srv/corp
"""
import argparse
import json
import os
import socketserver
import subprocess

from labauth import verify_password


class Shell(socketserver.StreamRequestHandler):
    def say(self, text):
        self.wfile.write((text + "\n").encode())

    def handle(self):
        users = json.load(open(f"{ARGS.root}/servers/admin_users.json"))
        unix_user = None
        for line in self.rfile:
            parts = line.decode(errors="replace").strip().split(" ", 2)
            cmd = parts[0].upper()
            if cmd == "LOGIN" and len(parts) == 3:
                u = users.get(parts[1])
                if u and verify_password(parts[2], u["salt"], u["hash"]):
                    unix_user = u["unix_user"]
                    self.say(f"OK welcome {parts[1]}")
                else:
                    self.say("DENIED")
            elif cmd == "WHOAMI":
                self.say(unix_user or "not logged in")
            elif cmd == "READ" and len(parts) >= 2:
                path = os.path.realpath(" ".join(parts[1:]))
                if not unix_user:
                    self.say("ERR login first")
                elif not path.startswith(ARGS.root + "/"):
                    self.say("ERR path outside " + ARGS.root)
                else:
                    # Read the file as the mapped Linux user, never as root.
                    r = subprocess.run(["setpriv", "--reuid", unix_user, "--regid", unix_user,
                                        "--init-groups", "cat", "--", path],
                                       capture_output=True, text=True)
                    if r.returncode == 0:
                        self.say(r.stdout.rstrip("\n"))
                        self.say("END")
                    else:
                        self.say("ERR " + (r.stderr.strip().splitlines() or ["read failed"])[-1])
            elif cmd == "QUIT":
                return
            else:
                self.say("ERR unknown command")


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--root", required=True)
    p.add_argument("--bind", default="10.0.30.10")
    p.add_argument("--port", type=int, default=2222)
    ARGS = p.parse_args()
    socketserver.ThreadingTCPServer.allow_reuse_address = True
    socketserver.ThreadingTCPServer((ARGS.bind, ARGS.port), Shell).serve_forever()

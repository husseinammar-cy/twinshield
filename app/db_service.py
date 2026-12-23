#!/usr/bin/env python3
"""db_service.py - tiny "database service" in the servers zone (port 5432).
One request per line:  SUMMARY  -> finance summary rows.  Anything else -> ERR.
Access control is done by the firewall (only the finance role reaches port 5432).

Usage: python3 db_service.py --root /srv/corp
"""
import argparse
import socketserver
import sqlite3


class DB(socketserver.StreamRequestHandler):
    def handle(self):
        for line in self.rfile:
            cmd = line.decode(errors="replace").strip().upper()
            if cmd == "SUMMARY":
                rows = sqlite3.connect(f"{ARGS.root}/db/finance.db").execute(
                    "SELECT quarter, total FROM summary").fetchall()
                out = "\n".join(f"{q} {t}" for q, t in rows) + "\nEND\n"
            elif cmd == "QUIT":
                return
            else:
                out = "ERR unknown command\n"
            self.wfile.write(out.encode())


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("--root", required=True)
    p.add_argument("--bind", default="10.0.30.10")
    p.add_argument("--port", type=int, default=5432)
    ARGS = p.parse_args()
    socketserver.ThreadingTCPServer.allow_reuse_address = True
    socketserver.ThreadingTCPServer((ARGS.bind, ARGS.port), DB).serve_forever()

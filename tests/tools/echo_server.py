#!/usr/bin/env python3
# echo_server.py - tiny TCP echo server for tests. Each line is sent back.
# Usage (inside a namespace): python3 echo_server.py <ip> <port>
import socketserver
import sys


class Echo(socketserver.StreamRequestHandler):
    def handle(self):
        for line in self.rfile:
            self.wfile.write(line)


socketserver.ThreadingTCPServer.allow_reuse_address = True
socketserver.ThreadingTCPServer((sys.argv[1], int(sys.argv[2])), Echo).serve_forever()

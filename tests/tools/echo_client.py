#!/usr/bin/env python3
# echo_client.py - keep ONE TCP connection open. For each line read from
# stdin, send it and print "OK <line>" if the echo comes back, else "FAIL <line>".
# Usage (inside a namespace): python3 echo_client.py <ip> <port>
import socket
import sys

s = socket.create_connection((sys.argv[1], int(sys.argv[2])), timeout=2)
f = s.makefile("rwb")
for line in sys.stdin:
    try:
        f.write(line.encode())
        f.flush()
        ok = f.readline().decode() == line
    except OSError:
        ok = False
    print(("OK   " if ok else "FAIL ") + line.strip(), flush=True)

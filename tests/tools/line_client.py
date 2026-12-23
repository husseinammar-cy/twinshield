#!/usr/bin/env python3
# line_client.py - send text lines to a TCP service and print what comes back.
# After each line it prints everything received until the service is quiet
# for 0.5 s. Usage (inside a namespace):
#   python3 line_client.py <ip> <port> "LINE 1" "LINE 2" ...
# Exit 1 if the connection cannot be made (blocked).
import socket
import sys

try:
    s = socket.create_connection((sys.argv[1], int(sys.argv[2])), timeout=3)
except OSError as e:
    print(f"BLOCKED ({e.__class__.__name__})")
    sys.exit(1)
s.settimeout(0.5)
for line in sys.argv[3:]:
    s.sendall((line + "\n").encode())
    data = b""
    try:
        while True:
            chunk = s.recv(4096)
            if not chunk:
                break
            data += chunk
    except socket.timeout:
        pass                                   # quiet for 0.5 s = answer complete
    print(data.decode(errors="replace").rstrip("\n") or "(no answer)")

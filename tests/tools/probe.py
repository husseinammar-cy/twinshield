#!/usr/bin/env python3
# probe.py - try one TCP connection. Exit 0 = OPEN, exit 1 = BLOCKED.
# Usage (inside a namespace): python3 probe.py <ip> <port> [timeout]
import socket
import sys

ip, port = sys.argv[1], int(sys.argv[2])
timeout = float(sys.argv[3]) if len(sys.argv) > 3 else 1.0
try:
    socket.create_connection((ip, port), timeout=timeout).close()
    print(f"OPEN    {ip}:{port}")
    sys.exit(0)
except OSError as e:
    print(f"BLOCKED {ip}:{port} ({e.__class__.__name__})")
    sys.exit(1)

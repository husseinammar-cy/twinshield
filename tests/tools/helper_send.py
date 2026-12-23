#!/usr/bin/env python3
# helper_send.py - send ONE raw JSON request to a fw helper socket, print the reply.
# Usage: python3 helper_send.py /run/selfheal/helper.sock '{"op":"add","ip":"10.0.10.12","role":"hr"}'
import socket
import sys

s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(5)
s.connect(sys.argv[1])
s.sendall((sys.argv[2] + "\n").encode())
print(s.makefile().readline().strip())

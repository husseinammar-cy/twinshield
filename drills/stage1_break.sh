#!/bin/bash
# stage1_break.sh - break the Stage 1 network on purpose (original network only).
# Do not read further if you want to solve it yourself. Hints: drills/stage1_hints.md
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
ip -n dmz route del default 2>/dev/null
echo "Something is broken. Symptom: from 'internet', ping 10.0.20.10 gets no reply."
echo "Find it and fix it. Hints are in drills/stage1_hints.md"

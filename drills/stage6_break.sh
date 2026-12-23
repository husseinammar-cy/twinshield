#!/bin/bash
# stage6_break.sh - break the twin so the loop cannot judge fixes.
# Hints: drills/stage6_hints.md   Solution: drills/stage6_solution.md
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
kill "$(cat state/twin_services/db.pid)" 2>/dev/null
echo "Something is wrong. Symptom: sudo python3 selfheal/loop.py stops at once"
echo "and refuses to choose any fix. The original network works fine."

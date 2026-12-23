#!/bin/bash
# stage7_break.sh - kill the portal so the demo looks broken on arrival.
# Hints: drills/stage7_hints.md   Solution: drills/stage7_solution.md
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
kill "$(cat state/services/portal.pid)" 2>/dev/null
rm -f state/services/portal.pid
echo "Done. Now run: sudo ./scripts/stage7_demo.sh status"
echo "The demo would fail at 'portal 10.0.20.10:8080'. Find it and fix it."

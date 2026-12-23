#!/bin/bash
# stage4_break.sh - break Linux access control on purpose (original, REAL root only).
# Hints: drills/stage4_hints.md   Solution: drills/stage4_solution.md
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
chmod g-s /srv/corp/hr
echo "Something is wrong. Symptom: HR staff say that new files in /srv/corp/hr"
echo "cannot be opened by their HR colleagues any more."

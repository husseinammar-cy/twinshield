#!/bin/bash
# stage4_data.sh - create the company folders, code and FAKE data.
# Usage: sudo ./scripts/stage4_data.sh            (original: /srv/corp)
# Ownership, SGID, sticky bit and ACLs are set by stage4_host.sh afterwards.
set -e
cd "$(dirname "$0")/.."
source scripts/lab.conf
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
ROOT="$CORP_ROOT"

echo "=== Stage 4 data in $ROOT ==="
mkdir -p "$ROOT"/{app,portal,db,servers,log,hr,finance,shared,share/hr,share/it,share/public}

# 1) Program code (copied, because lab_ users cannot read /home/kali)
cp app/*.py app/seed_users.json "$ROOT/app/"

# 2) Databases from the fake seed file
python3 "$ROOT/app/seed_db.py" "$ROOT"

# 3) Fake company files
printf "Welcome to the company file share.\n"            > "$ROOT/share/public/welcome.txt"
printf "HR handbook: 30 days leave per year.\n"            > "$ROOT/share/hr/handbook.txt"
printf "IT runbook: restart the portal with stage4.\n"     > "$ROOT/share/it/runbook.txt"
printf "name,salary\nAli Hassan,1800\nSara Kareem,2100\nOmar Saleh,1900\n" > "$ROOT/finance/salaries.csv"
printf "quarter,total\n2026-Q1,120500\n2026-Q2,131200\n"  > "$ROOT/finance/summary.csv"
echo "=== Done ==="

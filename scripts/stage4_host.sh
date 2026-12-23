#!/bin/bash
# stage4_host.sh - Linux access control for the lab (REAL root only).
# Usage: sudo ./scripts/stage4_host.sh
# Creates lab_ groups/users, sets owners, SGID, sticky bit and ACLs on /srv/corp,
# loads ONE AppArmor profile and adds auditd watches. Touches nothing else.
set -e
cd "$(dirname "$0")/.."
source scripts/lab.conf
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
if [ "$LAB_SANDBOX" = 1 ]; then echo "SANDBOX: stage4_host.sh needs real root. Skipped."; exit 0; fi
ROOT="$CORP_ROOT"
[ -d "$ROOT/finance" ] || { echo "ERROR: run scripts/stage4_data.sh first"; exit 2; }

echo "=== 0) let lab_ system users traverse the home dir ==="
# The services run as lab_portal / lab_files / lab_db (no login, no home). A home
# dir is often 0700, so these users cannot even traverse it to resolve a working
# directory or reach the project tools. We add ONLY traverse (o+x), not read (o+r):
# others still cannot list the home dir or read files whose own mode forbids it.
# Reversible with: chmod o-x /home/kali
HOME_DIR="$(cd "$(dirname "$0")/.."; cd ..; pwd)"      # parent of ~/selfheal-net, e.g. /home/kali
chmod o+x "$HOME_DIR" && echo "chmod o+x $HOME_DIR (traverse only, reversible with chmod o-x)"

echo "=== 1) groups and users (system accounts, no login shell, no home) ==="
for g in $LAB_GROUPS; do
    getent group "$g" >/dev/null || groupadd --system "$g"
done
make_user() {   # make_user <name> [extra groups]
    getent passwd "$1" >/dev/null && return 0
    useradd --system --no-create-home --shell /usr/sbin/nologin ${2:+--groups "$2"} "$1"
}
make_user lab_hr1        lab_hr,lab_staff
make_user lab_fin1       lab_finance,lab_staff
make_user lab_it1        lab_it,lab_staff
make_user lab_portal
make_user lab_files      lab_staff
make_user lab_db
make_user lab_svc_report
id lab_hr1; id lab_svc_report

echo "=== 2) owners and modes ==="
chown root:root "$ROOT";            chmod 755 "$ROOT"
chown -R root:root "$ROOT/app";     chmod -R a+rX,go-w "$ROOT/app"
chown -R lab_portal:lab_portal "$ROOT/portal"; chmod 700 "$ROOT/portal"; chmod 600 "$ROOT/portal/portal.db"
chown -R lab_db:lab_db "$ROOT/db";             chmod 700 "$ROOT/db";     chmod 600 "$ROOT/db/finance.db"
chown -R root:root "$ROOT/servers";            chmod 700 "$ROOT/servers"
chown root:root "$ROOT/log";                   chmod 755 "$ROOT/log"

echo "=== 3) SGID department folders: new files get the folder's group ==="
chown root:lab_hr      "$ROOT/hr";      chmod 2770 "$ROOT/hr"
chown root:lab_finance "$ROOT/finance"; chmod 2770 "$ROOT/finance"

echo "=== 4) shared folder: SGID + sticky (everyone writes, only owner deletes) ==="
chown root:lab_staff "$ROOT/shared";    chmod 3770 "$ROOT/shared"

echo "=== 5) file share for the file server (lab_files reads via group lab_staff) ==="
chown -R root:lab_staff "$ROOT/share"
find "$ROOT/share" -type d -exec chmod 2750 {} +
find "$ROOT/share" -type f -exec chmod 640 {} +

echo "=== 6) finance files and ACLs ==="
chown lab_fin1:lab_finance "$ROOT"/finance/*.csv; chmod 640 "$ROOT"/finance/*.csv
setfacl -m u:lab_svc_report:x "$ROOT/finance"                  # needed: report job enters the folder
setfacl -m u:lab_svc_report:r "$ROOT/finance/summary.csv"      # needed: report job reads the summary
setfacl -m u:lab_svc_report:r "$ROOT/finance/salaries.csv"     # EXCESSIVE on purpose (lab weakness)
getfacl --absolute-names "$ROOT/finance/salaries.csv"

echo "=== 7) AppArmor profile for the portal ==="
apparmor_parser -r apparmor/lab_portal
grep "^lab_portal " /sys/kernel/security/apparmor/profiles

echo "=== 8) auditd watches (OPTIONAL: the lab runs fine without it) ==="
# auditd may be unavailable in some VMs. It must never break the build, so this whole
# section is best-effort; the test treats auditd as optional (SKIP, not FAIL).
if ! systemctl is-active --quiet auditd 2>/dev/null; then
    systemctl start auditd 2>/dev/null && { mkdir -p state; touch state/auditd_started_by_lab; }  # cleanup stops it only then
fi
if systemctl is-active --quiet auditd 2>/dev/null; then
    auditctl -W "$ROOT/finance/salaries.csv" -p r -k lab_salaries 2>/dev/null || true   # remove any duplicate first
    auditctl -W "$ROOT/finance" -p a -k lab_finance_attr 2>/dev/null || true
    auditctl -w "$ROOT/finance/salaries.csv" -p r -k lab_salaries 2>/dev/null || true   # who READS salaries
    auditctl -w "$ROOT/finance" -p a -k lab_finance_attr 2>/dev/null || true             # who changes ACL/owner/mode
    auditctl -l | grep lab_ && echo "auditd watches set (optional feature: ON)" || echo "auditd active but watches not set (optional)"
else
    echo "auditd not available (optional feature: OFF, skipped)"
fi
echo "=== Done ==="

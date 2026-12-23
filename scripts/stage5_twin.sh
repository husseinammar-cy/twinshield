#!/bin/bash
# stage5_twin.sh - make the twin a COPY of the original network's current state.
# Usage: sudo ./scripts/stage5_twin.sh
# Copies: bridge isolation, live nft tables (rules, not set elements), Suricata
# rules, /srv/corp -> /srv/corp_twin (owners, modes, SGID, ACLs), then starts the
# twin's Suricata and services. The twin namespaces exist since Stage 1 and have
# NO link to the original network.
set -e
cd "$(dirname "$0")/.."
source scripts/lab.conf
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
for ns in fw twin_fw twin_internet twin_dmz twin_servers; do
    [ -e "/run/netns/$ns" ] || { echo "ERROR: namespace $ns is missing (Stage 1-4 first)"; exit 2; }
done
[ -f "$CORP_ROOT/portal/portal.db" ] || { echo "ERROR: $CORP_ROOT has no data (Stage 4 first)"; exit 2; }
T=twin_fw
mkdir -p state/twin_fw

echo "=== 1) firewall: copy the LIVE rules of fw into twin_fw ==="
for port in fw-hr fw-finance fw-it; do
    bridge -n "$T" link set dev "$port" isolated on
done
# -s = no counters, -t = no set elements (sessions are not copied, the twin starts clean)
{ echo "destroy table inet lab_base"; ip netns exec fw nft -s -t list table inet lab_base; } > state/twin_fw/lab_base.nft
{ echo "destroy table inet lab_auto"; ip netns exec fw nft -s list table inet lab_auto; } > state/twin_fw/lab_auto.nft
ip netns exec "$T" nft -f state/twin_fw/lab_base.nft
ip netns exec "$T" nft -f state/twin_fw/lab_auto.nft
scripts/base_hash.sh "$T" > state/twin_base.sha256
echo "original baseline hash: $(scripts/base_hash.sh fw)"
echo "twin     baseline hash: $(cat state/twin_base.sha256)"

echo "=== 2) data: copy /srv/corp -> /srv/corp_twin (keeps owners, modes, ACLs) ==="
./scripts/stage4_services.sh stop twin >/dev/null 2>&1 || true
rm -rf "$TWIN_ROOT"
cp -a "$CORP_ROOT" "$TWIN_ROOT"
rm -f "$TWIN_ROOT"/log/*.log                          # fresh logs for the twin
echo "copied $(find "$TWIN_ROOT" -type f | wc -l) files"

echo "=== 2b) ACLs: make the twin match the original (incl. the deliberate excessive ACL) ==="
# cp -a copies ACLs, but we RE-APPLY the lab's ACLs explicitly so the twin matches the
# original even if cp could not preserve them, or if stage4_host set them AFTER an earlier
# twin build. Same three setfacl commands as stage4_host, on the twin paths. (Real root only.)
if [ "$LAB_SANDBOX" != 1 ] && getent passwd lab_svc_report >/dev/null 2>&1; then
    setfacl -m u:lab_svc_report:x "$TWIN_ROOT/finance"              2>/dev/null || true   # enter the folder
    setfacl -m u:lab_svc_report:r "$TWIN_ROOT/finance/summary.csv"  2>/dev/null || true   # needed: report job
    setfacl -m u:lab_svc_report:r "$TWIN_ROOT/finance/salaries.csv" 2>/dev/null || true   # EXCESSIVE (lab weakness)
    if getfacl -p "$TWIN_ROOT/finance/salaries.csv" 2>/dev/null | grep -q '^user:lab_svc_report:r'; then
        echo "twin ACL set: u:lab_svc_report:r-- on salaries.csv (matches original)"
    else
        echo "WARNING: could not set the twin ACL (is lab_svc_report present?)"
    fi
else
    echo "ACL re-apply skipped (sandbox or lab users not created; cp -a already copied any ACLs)"
fi

echo "=== 3) auditd watches for the twin files (OPTIONAL, real root only) ==="
# best-effort: auditd is optional and must never break the twin build.
if [ "$LAB_SANDBOX" != 1 ] && systemctl is-active --quiet auditd 2>/dev/null; then
    auditctl -W "$TWIN_ROOT/finance/salaries.csv" -p r -k lab_twin_salaries 2>/dev/null || true
    auditctl -W "$TWIN_ROOT/finance" -p a -k lab_twin_finance_attr 2>/dev/null || true
    auditctl -w "$TWIN_ROOT/finance/salaries.csv" -p r -k lab_twin_salaries 2>/dev/null || true
    auditctl -w "$TWIN_ROOT/finance" -p a -k lab_twin_finance_attr 2>/dev/null || true
    echo "twin auditd watches set (optional)"
else
    echo "auditd skipped (sandbox or auditd not active; optional feature)"
fi

echo "=== 4) Suricata: same local rules, same automation rules as the original ==="
cp suricata/local.rules state/twin_fw/local.rules
if [ -f state/fw/auto.rules ]; then cp state/fw/auto.rules state/twin_fw/auto.rules; else : > state/twin_fw/auto.rules; fi
# the list of fixes already applied to the original (Stage 6) is copied too
if [ -f state/fw/applied.json ]; then cp state/fw/applied.json state/twin_fw/applied.json; else rm -f state/twin_fw/applied.json; fi
./scripts/stage3_suricata.sh restart twin

echo "=== 5) services in the twin ==="
./scripts/stage4_services.sh start twin
echo "=== Done: twin is ready ==="

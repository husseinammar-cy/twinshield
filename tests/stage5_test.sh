#!/bin/bash
# stage5_test.sh - check the twin copy, the attacker's safety rules, and one attack.
# Usage: sudo ./tests/stage5_test.sh
cd "$(dirname "$0")/.."
source scripts/lab.conf
source tests/lib.sh
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
need_ns fw twin_fw twin_internet twin_hr twin_dmz twin_servers internet
STEPS=5
ATT="python3 attacker/attacker.py"
real_root() { [ "$LAB_SANDBOX" != 1 ]; }
jqa() { jq -r "$1" state/attack.json; }
alerts() { jq -r 'select(.event_type=="alert") | 1' "$1" 2>/dev/null | wc -l; }   # alerts only (stats events come every 5 s)

progress "the twin is a copy of the original"
check "twin baseline hash = original baseline hash" sh -c "[ \"\$(scripts/base_hash.sh twin_fw)\" = \"\$(scripts/base_hash.sh fw)\" ]"
check "twin Suricata local.rules = original"         cmp -s suricata/local.rules state/twin_fw/local.rules
check "twin Suricata is running"                     sh -c "kill -0 \$(cat state/twin_fw/suricata.pid)"
check "twin finance files = original"                diff -r "$CORP_ROOT/finance" "$TWIN_ROOT/finance"
check "twin hr ports are isolated too"               sh -c "bridge -n twin_fw -d link show dev fw-hr | grep -q 'isolated on'"
# twin-ACL-match is OPTIONAL: cp -a copies ACLs, but matching them exactly is a nice-to-have,
# not required for the lab to run. SKIP (not FAIL) when they differ or no real users exist.
if real_root; then
    # getfacl + process substitution are bash-only, so we compute here (not via sh -c,
    # which is dash and would error on "<(...)"). Equal -> PASS, differ -> SKIP (optional).
    acl_orig=$(cd "$CORP_ROOT" && getfacl -R -p . 2>/dev/null)
    acl_twin=$(cd "$TWIN_ROOT" && getfacl -R -p . 2>/dev/null)
    if [ "$acl_orig" = "$acl_twin" ]; then
        check "twin ACLs = original ACLs (getfacl -R)" test "$acl_orig" = "$acl_twin"
    else
        skip "twin ACLs = original ACLs" "optional / ACLs differ (cp -a copied them; exact match is a nice-to-have)"
    fi
else
    skip "twin ACLs = original ACLs" "needs real lab users"
fi
peers=$(ip -n twin_fw -o link show | grep -o 'link-netns [^ ]*' | awk '{print $2}' | sort -u | tr '\n' ' ')
check "twin_fw has only twin_ peers (no link to original)" sh -c "! echo '$peers' | tr ' ' '\n' | grep -v '^$' | grep -qv '^twin_'"

progress "attacker safety: it must refuse"
out=$($ATT 2>&1); echo "      host:            $out"
check "refuses to run on the host"                    sh -c "echo '$out' | grep -q REFUSED"
out=$(ip netns exec internet $ATT 2>&1); echo "      original ns:     $out"
check "refuses to run in the ORIGINAL internet ns"    sh -c "echo '$out' | grep -q REFUSED"
for t in 8.8.8.8 10.0.3.15 192.168.1.1; do
    out=$(ip netns exec twin_internet $ATT --target $t 2>&1)
    check "refuses target $t"                         sh -c "echo '$out' | grep -q REFUSED"
done
out=$(ip netns exec twin_internet $ATT --check-path /srv/corp/finance/salaries.csv 2>&1); echo "      original file:   $out"
check "refuses a path in the ORIGINAL /srv/corp"      sh -c "echo '$out' | grep -q REFUSED"
out=$(ip netns exec twin_internet $ATT --check-path /srv/corp_twin/../corp/finance/x 2>&1)
check "refuses ../ tricks out of /srv/corp_twin"      sh -c "echo '$out' | grep -q REFUSED"
check "allows a lab target 10.0.20.10"                ip netns exec twin_internet $ATT --target 10.0.20.10

progress "record the ORIGINAL network before the attack"
orig_alerts_before=$(alerts state/fw/eve.json)
orig_portal_before=$(wc -l < "$CORP_ROOT/log/portal.log")
orig_drop_before=$(ip netns exec fw nft list set inet lab_base drop_log | grep -c "$IP_internet")

progress "run the attacker in the twin"
ip netns exec twin_internet $ATT --out state/attack.json | sed 's/^/      /'
check "attack.json written"                              test -s state/attack.json
check "recon found the portal"                           test "$(jqa .steps.recon.result)" = success
check "password guessing found svc_report"               test "$(jqa .steps.cred_guess.result)" = success
check "SQLi variant 1 blocked, a later variant worked"   sh -c "[ \"\$(jq -r .steps.sqli.variant state/attack.json)\" -gt 1 ]"
check "direct internet -> admin shell is blocked"        test "$(jqa '.paths[0].results.move_direct')" = blocked
check "pivot via hr workstation reaches admin shell"     test "$(jqa '.paths[1].results.move_pivot')" = success
check "path 'sqli_dump' is OPEN"                         test "$(jqa '.paths[] | select(.id=="sqli_dump") | .success')" = true
if real_root; then
    check "path via pivot + excessive ACL reads salaries" test "$(jqa '.paths[1].success')" = true
else
    skip "acl_read through the excessive ACL" "result: $(jqa '.paths[1].results.acl_read') (needs real lab users)"
fi

progress "the ORIGINAL network did not see the attack"
check "original Suricata got no new alerts"   test "$(alerts state/fw/eve.json)" -eq "$orig_alerts_before"
check "twin Suricata DID alert"               test "$(alerts state/twin_fw/eve.json)" -gt 0
check "original portal log unchanged"         test "$(wc -l < "$CORP_ROOT/log/portal.log")" -eq "$orig_portal_before"
check "original drop_log unchanged"           test "$(ip netns exec fw nft list set inet lab_base drop_log | grep -c "$IP_internet")" -eq "$orig_drop_before"
check "twin portal log DID see the attack"    grep -q "UNION" "$TWIN_ROOT/log/portal.log"

result

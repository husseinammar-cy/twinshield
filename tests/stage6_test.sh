#!/bin/bash
# stage6_test.sh - check the self-healing loop.
# Usage: sudo ./tests/stage6_test.sh
#   By default it tests ONLY the twin (never changes the original network).
#   Steps 5-6 (apply a verified fix to the ORIGINAL, then roll it back) run only with
#   LAB_ALLOW_ORIGINAL=1, or inside the isolated sandbox. To exercise the real
#   apply-to-original yourself: sudo ./scripts/stage6_loop.sh  (and type yes/no).
# Measurements: sudo python3 selfheal/measure.py
cd "$(dirname "$0")/.."
source scripts/lab.conf
source tests/lib.sh
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
need_ns fw twin_fw twin_internet twin_hr internet
STEPS=6
PY="python3"
cd_sh() { (cd selfheal && $PY -c "$1"); }

progress "chooser self test (pure logic, the expected VM rounds)"
check "choose.py self test" $PY selfheal/choose.py

progress "validator: only template drop rules may enter lab_auto"
check     "a template rule is accepted" cd_sh 'import fixes; fixes.validate_lab_auto(fixes.render_lab_auto(["NFT_BLOCK_USERS_ADMIN"]))'
check_not "an accept rule is refused"   cd_sh 'import fixes; fixes.validate_lab_auto(fixes.render_lab_auto([]).replace("policy accept;", "policy accept;\n ip saddr 1.2.3.4 accept"))'
check_not "a changed template is refused" cd_sh 'import fixes; fixes.validate_lab_auto(fixes.render_lab_auto(["NFT_BLOCK_USERS_ADMIN"]).replace("2222", "22"))'

progress "save -> apply -> rollback in the twin gives back the same state"
before_auto=$(ip netns exec twin_fw nft -s list table inet lab_auto | md5sum)
before_rules=$(md5sum < state/twin_fw/auto.rules)
cd_sh '
import fixes, json
from common import NETS
t = NETS["twin"]
b = fixes.save_state(t, "test")
fixes.apply_fixes(t, ["NFT_BLOCK_USERS_ADMIN", "SUR_SQLI_STRONG"])
open("../state/s6_backup", "w").write(b)' >/dev/null
check "after apply: lab_auto has the template rule"   sh -c "ip netns exec twin_fw nft list table inet lab_auto | grep -q 'NFT_BLOCK_USERS_ADMIN'"
check "after apply: auto.rules has sid 1000101"       grep -q "sid:1000101" state/twin_fw/auto.rules
check "after apply: twin Suricata loaded 5 rules"     grep -q "5 rules successfully loaded" state/twin_fw/suricata.log
check "after apply: twin baseline hash unchanged"     sh -c "[ \"\$(scripts/base_hash.sh twin_fw)\" = \"\$(cat state/twin_base.sha256)\" ]"
cd_sh 'import fixes; from common import NETS; fixes.rollback(NETS["twin"], open("../state/s6_backup").read())' >/dev/null
check "after rollback: lab_auto as before"            test "$(ip netns exec twin_fw nft -s list table inet lab_auto | md5sum)" = "$before_auto"
check "after rollback: auto.rules as before"          test "$(md5sum < state/twin_fw/auto.rules)" = "$before_rules"
check "after rollback: no applied.json"               test ! -e state/twin_fw/applied.json

progress "loop in the twin only (--no-apply)"
orig_auto=$(ip netns exec fw nft -s list table inet lab_auto | md5sum)
$PY selfheal/loop.py --no-apply | sed 's/^/      /' | grep -E "ROUND|CHOSEN|RESULT|VERIFIED|STOP|FAILED|open paths"
check "loop found a verified fix"                     sh -c "jq -e .success state/loop_result.json"
check "original lab_auto NOT changed by --no-apply"   test "$(ip netns exec fw nft -s list table inet lab_auto | md5sum)" = "$orig_auto"
check "original has no applied fixes"                 test ! -e state/fw/applied.json

# Steps 5-6 APPLY a verified fix to the ORIGINAL network and roll it back.
# By default we do NOT touch the original automatically (the user's rule).
# The sandbox (isolated) and an explicit LAB_ALLOW_ORIGINAL=1 turn them on.
if [ "$LAB_ALLOW_ORIGINAL" = 1 ] || [ "$LAB_SANDBOX" = 1 ]; then
    progress "loop with approval 'yes' -> the ORIGINAL is fixed"
    ./scripts/stage5_twin.sh >/dev/null                   # fresh twin copy first
    echo yes | $PY selfheal/loop.py | sed 's/^/      /' | grep -E "VERIFIED|Apply this|applied|saved|FAILED|Staff|fixed"
    FIXES=$(jq -r '.fixes | join(" ")' state/loop_result.json)
    check "original applied.json lists the fixes"         sh -c "[ -n '$FIXES' ] && for f in $FIXES; do grep -q \$f state/fw/applied.json || exit 1; done"
    check "original baseline hash unchanged"              sh -c "[ \"\$(scripts/base_hash.sh fw)\" = \"\$(cat state/base.sha256)\" ]"
    code=$(ip netns exec internet curl -s -m 3 -o /dev/null -w "%{http_code}" "http://$IP_dmz:8080/search?q=x%27%20UNION/**/SELECT%201,2--")
    echo "      original: SQLi comment trick now -> http $code"
    check "original: SQLi comment trick is blocked now"   test "$code" = "000"
    check "original: normal search still works"           sh -c "ip netns exec hr curl -s -m 3 'http://$IP_dmz:8080/search?q=Ali' | grep -q 'Ali Hassan'"

    progress "put the original back (rollback to the saved state) and rebuild the twin"
    B=$(ls -d state/backups/*_fw_before_apply | tail -1)
    cd_sh "import fixes; from common import NETS; fixes.rollback(NETS['original'], '../$B')" >/dev/null
    check "original rolled back: no applied fixes"        sh -c "[ ! -e state/fw/applied.json ] || [ \"\$(cat state/fw/applied.json)\" = '[]' ]"
    check "original rolled back: SQLi trick passes again (lab weakness back)" \
          sh -c "ip netns exec internet curl -s -m 3 'http://$IP_dmz:8080/search?q=x%27%20UNION/**/SELECT%20username,role%20FROM%20users--' | grep -q svc_report"
    ./scripts/stage5_twin.sh >/dev/null
    check "twin rebuilt = original"                        sh -c "[ \"\$(scripts/base_hash.sh twin_fw)\" = \"\$(scripts/base_hash.sh fw)\" ]"
else
    progress "apply-to-original test SKIPPED (set LAB_ALLOW_ORIGINAL=1 to include it)"
    skip "loop applies a verified fix to the ORIGINAL" "would change the real original network; run 'sudo ./scripts/stage6_loop.sh' yourself and type yes/no"
    progress "(apply-to-original rollback also skipped)"
fi
rm -f state/s6_backup
result

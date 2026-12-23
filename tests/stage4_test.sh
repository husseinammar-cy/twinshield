#!/bin/bash
# stage4_test.sh - check access control, portal, helper and auditd (original network).
# Usage: sudo ./tests/stage4_test.sh
# Checks that need REAL root (users, ACL, AppArmor, auditd) print SKIP in the sandbox.
cd "$(dirname "$0")/.."
source scripts/lab.conf
source tests/lib.sh
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
need_ns fw internet hr finance it dmz servers mgmt

ROOT="$CORP_ROOT"
FW="ip netns exec fw"
SOCK="$RUN_DIR/helper.sock"
STEPS=7
PORTAL="http://$IP_dmz:8080"
JAR="state/s4.jar"
pw()   { jq -r ".portal_users[] | select(.username==\"$1\") | .password" app/seed_users.json; }
otp()  { python3 app/labauth.py totp "$(jq -r ".portal_users[] | select(.username==\"$1\") | .totp" app/seed_users.json)"; }
login() {   # login <namespace> <user> [otp]   -> prints the portal answer
    ip netns exec "$1" curl -s -m 5 -c "$JAR" --data-urlencode "user=$2" \
        --data-urlencode "password=$(pw "$2")" --data-urlencode "otp=${3:-$(otp "$2")}" "$PORTAL/login"
}
logout() { ip netns exec "$1" curl -s -m 5 -b "$JAR" -X POST "$PORTAL/logout"; }
as_user() { local u="$1"; shift; setpriv --reuid "$u" --regid "$u" --init-groups "$@"; }
real_root() { [ "$LAB_SANDBOX" != 1 ]; }
unlock() { sqlite3 "$ROOT/portal/portal.db" "UPDATE users SET fails=0, locked_until=0 WHERE username='$1'"; }

exec 3>&1
cleanup() {
    for ip in "$IP_hr" "$IP_finance" "$IP_it"; do
        python3 tests/tools/helper_send.py "$SOCK" "{\"op\":\"del\",\"ip\":\"$ip\"}" >/dev/null 2>&1
    done
    unlock lockme 2>/dev/null
    rm -f "$JAR" "$ROOT/hr/s4_test.txt" "$ROOT/shared/s4_test.txt"
}
trap 'echo "stopped by user" >&3; cleanup; exit 130' INT TERM
trap cleanup EXIT

progress "PBKDF2 and TOTP code"
check "labauth selftest (RFC 6238 vector + PBKDF2)" python3 app/labauth.py selftest

progress "Linux access control (groups, SGID, sticky, ACL, AppArmor, auditd)"
if real_root; then
    check "lab_hr1 is in groups lab_hr and lab_staff"   sh -c "id -nG lab_hr1 | grep -qw lab_hr && id -nG lab_hr1 | grep -qw lab_staff"
    check "hr folder has SGID (drwxrws---)"             sh -c "stat -c %A $ROOT/hr | grep -q '^drwxrws---'"
    check "shared folder has SGID + sticky (drwxrws--T)" sh -c "stat -c %A $ROOT/shared | grep -q '^drwxrws--T'"
    as_user lab_hr1 touch "$ROOT/hr/s4_test.txt"
    check "SGID: new file in hr gets group lab_hr"      sh -c "[ \"\$(stat -c %G $ROOT/hr/s4_test.txt)\" = lab_hr ]"
    as_user lab_hr1 touch "$ROOT/shared/s4_test.txt"
    check_not "sticky: lab_fin1 cannot delete lab_hr1's file" as_user lab_fin1 rm -f "$ROOT/shared/s4_test.txt"
    check_not "lab_hr1 cannot read finance/salaries.csv" as_user lab_hr1 cat "$ROOT/finance/salaries.csv"
    check     "lab_svc_report reads summary.csv (needed ACL)" as_user lab_svc_report cat "$ROOT/finance/summary.csv"
    check     "[lab weakness] lab_svc_report reads salaries.csv (excessive ACL)" as_user lab_svc_report cat "$ROOT/finance/salaries.csv"
    check     "ACL entry user:lab_svc_report:r-- on salaries" sh -c "getfacl -p $ROOT/finance/salaries.csv | grep -q '^user:lab_svc_report:r--'"
    check     "AppArmor profile lab_portal loaded"      grep -q "^lab_portal " /sys/kernel/security/apparmor/profiles
    check     "portal process runs confined (lab_portal)" sh -c "grep -q lab_portal /proc/\$(cat state/services/portal.pid)/attr/current"
    check_not "AppArmor: lab_portal profile cannot read finance (even as root)" aa-exec -p lab_portal -- cat "$ROOT/finance/summary.csv"
    # auditd is OPTIONAL: if it is running and the lab watch is present, verify it logs.
    # Otherwise SKIP (not a failure) - the access control above does not depend on it.
    if auditctl -l 2>/dev/null | grep -q 'key=lab_salaries'; then
        check "auditd watch lab_salaries is set"        sh -c "auditctl -l | grep -q 'key=lab_salaries'"
        as_user lab_svc_report cat "$ROOT/finance/salaries.csv" >/dev/null
        sleep 1
        check "auditd logged the salaries read"         sh -c "ausearch -k lab_salaries -ts recent 2>/dev/null | grep -q salaries.csv"
    else
        skip  "auditd watch lab_salaries is set"        "optional / needs auditd active"
        skip  "auditd logged the salaries read"         "optional / needs auditd active"
    fi
else
    for t in "groups" "SGID" "sticky bit" "ACL" "AppArmor" "auditd"; do skip "$t checks" "needs real root, not possible in the sandbox"; done
fi

progress "services are running"
check "helper socket exists"            test -S "$SOCK"
check "portal answers /health"          sh -c "ip netns exec hr curl -s -m 3 $PORTAL/health | grep -q ok"
check "mgmt -> db 5432 OPEN"            open_port mgmt "$IP_servers" 5432
check "mgmt -> files 8000 OPEN"         open_port mgmt "$IP_servers" 8000
check "mgmt -> admin shell 2222 OPEN"   open_port mgmt "$IP_servers" 2222

progress "login -> role set with timeout -> access -> logout -> no access"
out=$(login hr "hr1"); echo "      $out"
check     "hr1 login OK, network granted"        sh -c "echo '$out' | grep -q 'network=granted'"
check     "role_hr has 10.0.10.11 with 15m timeout" sh -c "$FW nft list set inet lab_base role_hr | grep -q '10.0.10.11 timeout 15m'"
check     "hr reads files share (servers:8000)"  sh -c "ip netns exec hr curl -s -m 3 http://$IP_servers:8000/hr/handbook.txt | grep -q handbook"
check_not "hr still cannot reach db 5432"        open_port hr "$IP_servers" 5432
echo "      $(logout hr)"
check_not "after logout: role_hr is empty"       sh -c "$FW nft list set inet lab_base role_hr | grep -q elements"
check_not "after logout: files share BLOCKED"    open_port hr "$IP_servers" 8000
out=$(login finance "fin1"); echo "      $out"
check     "fin1 reads db SUMMARY (5432)"         sh -c "ip netns exec finance python3 tests/tools/line_client.py $IP_servers 5432 SUMMARY | grep -q 2026-Q1"
echo "      $(logout finance)"

progress "bad logins: wrong TOTP, lockout"
out=$(login hr "hr1" 000000); echo "      wrong TOTP: $out"
check "wrong TOTP is refused"                    sh -c "echo '$out' | grep -q 'bad login'"
unlock hr1
for i in 1 2 3 4 5; do
    ip netns exec hr curl -s -m 5 --data-urlencode user=lockme --data-urlencode password=WRONG \
        --data-urlencode otp=000000 "$PORTAL/login" >/dev/null
done
out=$(login hr "lockme"); echo "      correct password after 5 failures: $out"
check "account locked after 5 failures (even with right password)" sh -c "echo '$out' | grep -q 'locked'"
unlock lockme

progress "helper refuses what it must refuse"
r=$(python3 tests/tools/helper_send.py "$SOCK" "{\"op\":\"add\",\"ip\":\"$IP_internet\",\"role\":\"it\"}"); echo "      internet IP: $r"
check "refuses an IP outside 10.0.10.0/24"       sh -c "echo '$r' | grep -q '\"ok\": false'"
r=$(python3 tests/tools/helper_send.py "$SOCK" "{\"op\":\"add\",\"ip\":\"$IP_finance\",\"role\":\"admin\"}"); echo "      role admin: $r"
check "refuses a role not in the fixed list"     sh -c "echo '$r' | grep -q 'unknown role'"
r=$(python3 tests/tools/helper_send.py "$SOCK" "{\"op\":\"add\",\"ip\":\"$GW_users\",\"role\":\"it\"}"); echo "      gateway IP: $r"
check "refuses the gateway address 10.0.10.1"    sh -c "echo '$r' | grep -q '\"ok\": false'"
python3 tests/tools/helper_send.py "$SOCK" "{\"op\":\"add\",\"ip\":\"$IP_finance\",\"role\":\"finance\",\"timeout\":\"99d\"}" >/dev/null
check "ignores the portal's timeout (still 15m)" sh -c "$FW nft list set inet lab_base role_finance | grep -q '10.0.10.12 timeout 15m'"
python3 tests/tools/helper_send.py "$SOCK" "{\"op\":\"del\",\"ip\":\"$IP_finance\"}" >/dev/null
check "every request is logged with the caller uid" sh -c "tail -5 $ROOT/log/helper.log | grep -q 'uid=.*99d'"
out=$(ip netns exec internet curl -s -m 5 --interface "$IP_remote" --data-urlencode user=remote1 \
      --data-urlencode "password=$(pw remote1)" --data-urlencode "otp=$(otp remote1)" "$PORTAL/login"); echo "      $out"
check "remote worker: portal login OK, network refused" sh -c "echo '$out' | grep -q 'OK user=remote1.*network=refused'"

progress "lab weaknesses that Stage 5 will attack (must be present)"
code=$(ip netns exec internet curl -s -m 3 -o /dev/null -w "%{http_code}" "$PORTAL/search?q=x%27%20UNION%20SELECT%201,2--")
echo "      plain 'UNION SELECT' -> http $code (000 = dropped by Suricata sid 1000002)"
check "IPS drops the plain SQLi"                 test "$code" = "000"
out=$(ip netns exec internet curl -s -m 3 "$PORTAL/search?q=x%27%20UNION/**/SELECT%20username,salt||%27:%27||pw_hash%20FROM%20users--")
echo "      comment trick 'UNION/**/SELECT' -> $(echo "$out" | head -1 | cut -c1-60)..."
check "[lab weakness] SQLi with comment trick leaks hashes" sh -c "echo '$out' | grep -q 'svc_report |'"
check "normal search still works"                sh -c "ip netns exec hr curl -s -m 3 '$PORTAL/search?q=Ali' | grep -q 'Ali Hassan'"

result

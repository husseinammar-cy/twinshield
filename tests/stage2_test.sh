#!/bin/bash
# stage2_test.sh - check the Stage 2 firewall (original network).
# Usage: sudo ./tests/stage2_test.sh
cd "$(dirname "$0")/.."
source scripts/lab.conf
source tests/lib.sh
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
need_ns fw internet hr finance it dmz servers mgmt

FW="ip netns exec fw"
STEPS=5

# Test listeners: started here, always stopped at the end (even on Ctrl+C).
exec 3>&1
PIDS=""
stop_all() {
    [ -n "$PIDS" ] && kill $PIDS 2>/dev/null
    PIDS=""
    $FW nft flush set inet lab_base role_hr 2>/dev/null
    rm -f state/s2.fifo
}
trap 'echo "stopped by user" >&3; stop_all; exit 130' INT TERM
trap stop_all EXIT
listen() {      # listen <namespace> <ip> <port>
    ip netns exec "$1" python3 tests/tools/echo_server.py "$2" "$3" & PIDS="$PIDS $!"
}

progress "baseline loaded and unchanged"
check "table inet lab_base exists"            $FW nft list table inet lab_base
check "table inet lab_auto exists"            $FW nft list table inet lab_auto
check "forward policy is drop"                sh -c "$FW nft list chain inet lab_base forward | grep -q 'policy drop'"
check "no plain 'established accept' in forward" sh -c "! $FW nft list chain inet lab_base forward | grep -q 'established,related accept'"
check "baseline hash = approved hash"         sh -c "[ \"\$(scripts/base_hash.sh fw)\" = \"\$(cat state/base.sha256)\" ]"

progress "bridge port isolation in the users zone"
check     "fw-hr port is isolated"            sh -c "bridge -n fw -d link show dev fw-hr | grep -q 'isolated on'"
check_not "hr -> finance blocked (isolation)" ip netns exec hr ping -c1 -W1 "$IP_finance"
check_not "finance -> it blocked (isolation)" ip netns exec finance ping -c1 -W1 "$IP_it"
check_not "it -> hr blocked (isolation)"      ip netns exec it ping -c1 -W1 "$IP_hr"
check     "hr -> gateway still works"         ip netns exec hr ping -c1 -W1 "$GW_users"
check     "finance -> gateway still works"    ip netns exec finance ping -c1 -W1 "$GW_users"
check     "it -> gateway still works"         ip netns exec it ping -c1 -W1 "$GW_users"

progress "micro-segmentation (test listeners on dmz and servers)"
listen dmz "$IP_dmz" 8080
for port in 8000 5432 2222; do listen servers "$IP_servers" $port; done
sleep 1
check     "internet -> dmz:8080 (portal) OPEN"       open_port internet "$IP_dmz" 8080
check_not "internet -> servers:2222 BLOCKED"         open_port internet "$IP_servers" 2222
check_not "internet -> servers:8000 BLOCKED"         open_port internet "$IP_servers" 8000
check_not "internet -> hr BLOCKED (ping)"            ip netns exec internet ping -c1 -W1 "$IP_hr"
check     "hr -> dmz:8080 (portal) OPEN"             open_port hr "$IP_dmz" 8080
check_not "hr -> servers:8000 BLOCKED (not logged in)" open_port hr "$IP_servers" 8000
check_not "dmz -> servers:5432 BLOCKED"              open_port dmz "$IP_servers" 5432
check_not "dmz -> internet BLOCKED (no egress)"      ip netns exec dmz ping -c1 -W1 "$IP_internet"
check     "mgmt -> servers:2222 OPEN"                open_port mgmt "$IP_servers" 2222

progress "role set with timeout (dynamic layer)"
$FW nft add element inet lab_base role_hr "{ $IP_hr timeout 3s }"
echo "      $($FW nft list set inet lab_base role_hr | grep -o 'elements = .*')"
check     "hr in role_hr -> servers:8000 OPEN"       open_port hr "$IP_servers" 8000
check_not "hr in role_hr -> servers:5432 BLOCKED"    open_port hr "$IP_servers" 5432
check_not "finance (no role) -> servers:8000 BLOCKED" open_port finance "$IP_servers" 8000
echo "      waiting 4 s for the 3 s timeout ..."
sleep 4
check_not "after timeout: role_hr is empty"          sh -c "$FW nft list set inet lab_base role_hr | grep -q elements"
check_not "after timeout: hr -> servers:8000 BLOCKED" open_port hr "$IP_servers" 8000
check     "baseline hash unchanged after set changes" sh -c "[ \"\$(scripts/base_hash.sh fw)\" = \"\$(cat state/base.sha256)\" ]"

progress "revoke access: set delete alone is NOT enough, conntrack delete is"
$FW nft add element inet lab_base role_hr "{ $IP_hr timeout 60s }"
rm -f state/s2.fifo; mkfifo state/s2.fifo
ip netns exec hr python3 tests/tools/echo_client.py "$IP_servers" 8000 < state/s2.fifo > state/s2.log 2>&1 &
PIDS="$PIDS $!"
exec 4> state/s2.fifo
echo msg1 >&4; sleep 0.5
$FW nft delete element inet lab_base role_hr "{ $IP_hr }"
echo msg2 >&4; sleep 0.5
echo "      conntrack: $($FW conntrack -D -s "$IP_hr" 2>&1 | grep 'flow entries')"
echo msg3 >&4; sleep 2.5
exec 4>&-
sleep 0.3
sed 's/^/      client: /' state/s2.log
check "msg1 OK (logged in, connection open)"            grep -q "^OK   msg1" state/s2.log
check "msg2 still OK after set delete (established!)"   grep -q "^OK   msg2" state/s2.log
check "msg3 FAILS after conntrack -D"                   grep -q "^FAIL msg3" state/s2.log

result

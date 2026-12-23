#!/bin/bash
# stage3_test.sh - check Suricata inline IPS in fw (original network).
# Usage: sudo ./tests/stage3_test.sh
# It restarts Suricata a few times (alert mode, drop mode) and ends in drop mode.
cd "$(dirname "$0")/.."
source scripts/lab.conf
source tests/lib.sh
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
need_ns fw internet dmz

FW="ip netns exec fw"
EVE="state/fw/eve.json"
STEPS=6
SQLI="http://$IP_dmz:8080/search?q=x%27%20UNION%20SELECT%201,2--"
NORMAL="http://$IP_dmz:8080/"

exec 3>&1
WEB_PID=""
cleanup() {
    [ -n "$WEB_PID" ] && kill "$WEB_PID" 2>/dev/null; WEB_PID=""
    $FW nft delete element inet lab_base quarantine "{ $IP_internet }" 2>/dev/null
    # always leave Suricata running with the normal rules
    [ -f state/fw/suricata.pid ] || ./scripts/stage3_suricata.sh start >/dev/null 2>&1
}
trap 'echo "stopped by user" >&3; cleanup; exit 130' INT TERM
trap cleanup EXIT

http_code() {   # http_code <url>  -> prints 200, or 000 if no answer in 3 s
    ip netns exec internet curl -s -m 3 -o /dev/null -w "%{http_code}" "$1"
}
count_sid() {   # count_sid <sid> <action>  -> number of alert events in eve.json
    [ -f "$EVE" ] || { echo 0; return; }
    jq -r "select(.event_type==\"alert\" and .alert.signature_id==$1 and .alert.action==\"$2\") | 1" "$EVE" | wc -l
}

# A web server on dmz:8080 is needed. Use the portal if it runs, else a test one.
if ! ip netns exec dmz python3 tests/tools/probe.py "$IP_dmz" 8080 >/dev/null 2>&1; then
    ip netns exec dmz python3 -m http.server 8080 --bind "$IP_dmz" --directory tests/tools >/dev/null 2>&1 &
    WEB_PID=$!
    sleep 1
fi

progress "start Suricata with the ALERT version of the SQLi rule"
LOCAL_RULES="$(pwd)/suricata/local_alert.rules" ./scripts/stage3_suricata.sh restart | sed 's/^/      /'
check "Suricata process is running"               sh -c "kill -0 \$(cat state/fw/suricata.pid)"
check "to_ips chain sends to queue 0 (no bypass)" sh -c "$FW nft list chain inet lab_base to_ips | grep -q 'queue to 0' && ! $FW nft list chain inet lab_base to_ips | grep -q bypass"
check "established traffic jumps to to_ips"       sh -c "$FW nft list chain inet lab_base forward | grep -q 'established,related jump to_ips'"
check "quarantine rule comes before to_ips"       sh -c "$FW nft -a list chain inet lab_base forward | awk '/quarantine/{q=NR} /jump to_ips/{if(!j)j=NR} END{exit !(q && q<j)}'"

progress "alert mode: request passes, alert is logged"
before=$(count_sid 1000002 allowed)
code=$(http_code "$SQLI"); echo "      SQLi request -> http $code"
sleep 2
after=$(count_sid 1000002 allowed)
check "SQLi request answered (alert does not block)" test "$code" != "000"
check "alert 1000002 logged with action=allowed"    test "$after" -gt "$before"

progress "drop mode: same request is blocked"
./scripts/stage3_suricata.sh restart | sed 's/^/      /'
before=$(count_sid 1000002 blocked)
code=$(http_code "$SQLI"); echo "      SQLi request -> http $code"
sleep 2
after=$(count_sid 1000002 blocked)
check "SQLi request gets no answer (dropped)"       test "$code" = "000"
check "alert 1000002 logged with action=blocked"    test "$after" -gt "$before"
code=$(http_code "$NORMAL"); echo "      normal request -> http $code"
check "normal request still works (no false positive)" test "$code" != "000"

progress "veth checksums"
check "tx offload off on fw-dmz"       sh -c "$FW ethtool -k fw-dmz | grep -q 'tx-checksumming: off'"
check "tx offload off on internet nic0" sh -c "ip netns exec internet ethtool -k nic0 | grep -q 'tx-checksumming: off'"
echo "      waiting 6 s for Suricata stats ..."
sleep 6
inv=$(jq -r 'select(.event_type=="stats") | .stats.tcp.invalid_checksum' "$EVE" | tail -1)
echo "      Suricata tcp.invalid_checksum = ${inv:-none}"
check "Suricata sees 0 invalid TCP checksums" test "${inv:-x}" = 0

progress "quarantine drops BEFORE the queue"
$FW nft add element inet lab_base quarantine "{ $IP_internet timeout 30s }"
before=$(jq -r 'select(.event_type=="alert") | 1' "$EVE" | wc -l)
code=$(http_code "$SQLI"); echo "      SQLi request from quarantined IP -> http $code"
sleep 2
after=$(jq -r 'select(.event_type=="alert") | 1' "$EVE" | wc -l)
qpk=$($FW nft list chain inet lab_base forward | grep 'saddr @quarantine' | grep -o 'packets [0-9]*' | cut -d' ' -f2)
echo "      quarantine counter: $qpk packets; new Suricata alerts: $((after-before))"
check "quarantined request gets no answer"          test "$code" = "000"
check "quarantine counter went up"                  test "${qpk:-0}" -gt 0
check "Suricata never saw it (no new alert)"        test "$after" -eq "$before"
$FW nft delete element inet lab_base quarantine "{ $IP_internet }"

progress "fail-closed: no Suricata = no traffic"
./scripts/stage3_suricata.sh stop | sed 's/^/      /'
code=$(http_code "$NORMAL"); echo "      normal request with Suricata stopped -> http $code"
check "traffic blocked while Suricata is down"      test "$code" = "000"
./scripts/stage3_suricata.sh start | sed 's/^/      /'
code=$(http_code "$NORMAL"); echo "      normal request after start -> http $code"
check "traffic works again after start"             test "$code" != "000"

result

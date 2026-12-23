#!/bin/bash
# stage1_test.sh - check the Stage 1 network. Prints PASS/FAIL for each check.
# Usage: sudo ./tests/stage1_test.sh

cd "$(dirname "$0")/../scripts"
source ./lab.conf

if [ "$(id -u)" -ne 0 ]; then
    echo "Run me with sudo."
    exit 1
fi

# Stop early with a clear message if the network is not built.
missing=""
for P in "" "$TWIN_PREFIX"; do
    for ns in $LAB_NAMESPACES; do
        [ -e "/run/netns/${P}${ns}" ] || missing="$missing ${P}${ns}"
    done
done
if [ -n "$missing" ]; then
    echo "ERROR: missing namespaces:$missing"
    echo "Build the network first: sudo ./scripts/stage1_network.sh"
    exit 2
fi

# If we stop in the middle (Ctrl+C) while dmz is down, bring it back up.
DMZ_IS_DOWN=no
# Keep a copy of the real screen output on fd 3. A trap can run while a command's
# output is sent to /dev/null; printing to fd 3 makes sure we still see its message.
exec 3>&1

restore_dmz() {
    if [ "$DMZ_IS_DOWN" = yes ]; then
        echo "restoring dmz (nic0 up + default route)" >&3
        ip -n dmz link set nic0 up
        ip -n dmz route replace default via "$GW_dmz"
        DMZ_IS_DOWN=no
    fi
}
trap 'echo >&3; echo "stopped by user" >&3; restore_dmz; exit 130' INT TERM
trap restore_dmz EXIT

# Progress: print which part of the test is running.
STEP=0
STEPS=5
progress() {
    STEP=$((STEP+1))
    echo "[$STEP/$STEPS] $1 ..."
}

PASS=0
FAIL=0
check() {   # check "description" command...
    desc="$1"; shift
    if "$@" >/dev/null 2>&1; then
        echo "PASS  $desc"; PASS=$((PASS+1))
    else
        echo "FAIL  $desc"; FAIL=$((FAIL+1))
    fi
}
check_not() {   # the command must FAIL for the check to pass
    desc="$1"; shift
    if "$@" >/dev/null 2>&1; then
        echo "FAIL  $desc"; FAIL=$((FAIL+1))
    else
        echo "PASS  $desc"; PASS=$((PASS+1))
    fi
}
ping1() {   # ping1 <namespace> <ip>
    ip netns exec "$1" ping -c1 -W1 "$2"
}

# Host gateway and host address (only used as targets that must NOT be reachable).
HOST_GW=$(ip route show default | awk '{print $3; exit}')
HOST_IP=$(ip -4 -o addr show dev eth1 2>/dev/null | awk '{print $4; exit}' | cut -d/ -f1)

for P in "" "$TWIN_PREFIX"; do
    progress "network '${P:-original}': namespaces, routing, no real internet"

    # 1) All namespaces exist.
    for ns in $LAB_NAMESPACES; do
        check "namespace ${P}${ns} exists" test -e "/run/netns/${P}${ns}"
    done

    # 2) Forwarding is on in fw.
    check "${P}fw ip_forward = 1" \
        test "$(ip netns exec "${P}fw" cat /proc/sys/net/ipv4/ip_forward)" = 1

    # 3) Each endpoint reaches its gateway.
    check "${P}internet -> gw 203.0.113.1" ping1 "${P}internet" "$GW_internet"
    check "${P}hr -> gw 10.0.10.1"         ping1 "${P}hr"       "$GW_users"
    check "${P}dmz -> gw 10.0.20.1"        ping1 "${P}dmz"      "$GW_dmz"
    check "${P}servers -> gw 10.0.30.1"    ping1 "${P}servers"  "$GW_servers"
    check "${P}mgmt -> gw 10.0.99.1"       ping1 "${P}mgmt"     "$GW_mgmt"

    # 4) Routing between zones works (no firewall yet in Stage 1).
    check "${P}internet -> dmz portal"  ping1 "${P}internet" "$IP_dmz"
    check "${P}hr -> servers"           ping1 "${P}hr"       "$IP_servers"
    check "${P}finance -> dmz"          ping1 "${P}finance"  "$IP_dmz"
    check "${P}it -> mgmt"              ping1 "${P}it"       "$IP_mgmt"
    check "${P}mgmt -> internet"        ping1 "${P}mgmt"     "$IP_internet"
    check "${P}hr -> finance (same zone, bridge)" ping1 "${P}hr" "$IP_finance"

    # 5) No lab namespace can reach the real world.
    for ns in $LAB_NAMESPACES; do
        check_not "${P}${ns} cannot reach 8.8.8.8"           ping1 "${P}${ns}" 8.8.8.8
        check_not "${P}${ns} cannot reach host gw $HOST_GW"  ping1 "${P}${ns}" "$HOST_GW"
        check_not "${P}${ns} cannot reach host eth1 $HOST_IP" ping1 "${P}${ns}" "$HOST_IP"
    done
done

progress "twin isolation: veth peers"
# 6) Every veth in twin_fw has its peer in a twin_ namespace, and the
#    original fw has no peer in a twin_ namespace.
twin_peers=$(ip -n twin_fw -o link show | grep -o 'link-netns [^ ]*' | awk '{print $2}' | sort -u | tr '\n' ' ')
orig_peers=$(ip -n fw      -o link show | grep -o 'link-netns [^ ]*' | awk '{print $2}' | sort -u | tr '\n' ' ')
echo "info  twin_fw peers: $twin_peers"
echo "info  fw peers:      $orig_peers"
check     "all twin_fw peers are twin_ namespaces" sh -c "! echo '$twin_peers' | tr ' ' '\n' | grep -v '^$' | grep -qv '^twin_'"
check_not "original fw has no twin_ peer"           sh -c "echo '$orig_peers' | grep -q 'twin_'"

# 7) Behaviour proof: take the ORIGINAL dmz down; the TWIN dmz must still answer,
#    and the original must not.
progress "twin isolation: take original dmz down and up"
DMZ_IS_DOWN=yes
ip -n dmz link set nic0 down
check_not "original internet -> dmz fails while dmz is down" ping1 internet "$IP_dmz"
check     "twin internet -> twin dmz still works"            ping1 twin_internet "$IP_dmz"
ip -n dmz link set nic0 up
ip -n dmz route replace default via "$GW_dmz"   # route is removed when the link goes down
DMZ_IS_DOWN=no

# Wait up to 5 s for dmz to answer again. The ping while dmz was down left fw's
# ARP entry for 10.0.20.10 INCOMPLETE; fw only asks again every 1 s
# (retrans_time_ms=1000), so the first reply can take ~0.5-1.1 s.
# We wait and report the time. We do NOT flush ARP: that would hide real behaviour.
printf "      waiting for dmz to answer again (max 5 s) "
t0=$(date +%s%N)
back=no
while [ $(( ($(date +%s%N) - t0) / 1000000 )) -lt 5000 ]; do
    if ping1 internet "$IP_dmz" >/dev/null 2>&1; then back=yes; break; fi
    printf "."
done
waited=$(( ($(date +%s%N) - t0) / 1000000 ))
echo
[ "$waited" -gt 5000 ] && back=no     # a reply after the 5 s limit still counts as FAIL
check "original internet -> dmz works again (waited ${waited} ms, max 5000)" test "$back" = yes

progress "host safety"
# 8) The host has no lab interfaces and host forwarding is not changed by the lab.
check_not "host has no nic0/fw-*/br-users interfaces" sh -c "ip -o link show | grep -Eq ' (nic0|fw-[a-z]+|br-users)[@:]'"
echo "info  host ip_forward = $(cat /proc/sys/net/ipv4/ip_forward) (the lab never changes it)"
echo "info  host interfaces:"; ip -br link show | sed 's/^/      /'

echo "================================"
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]

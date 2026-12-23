#!/bin/bash
# stage1_diag.sh - find WHY "internet -> dmz" is sometimes slow after dmz goes down/up.
# Takes dmz down and up 20 times. Each time it measures how long until ping works
# again (max 2 s) and, if it was slow, prints the link, ARP and route state.
# dmz is always brought back up, even on Ctrl+C.
# Usage: sudo ./tests/stage1_diag.sh

if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi

# Stop early with a clear message if the namespaces we need are missing.
for ns in fw internet dmz; do
    if [ ! -e "/run/netns/$ns" ]; then
        echo "ERROR: namespace '$ns' is missing."
        echo "Build the network first: sudo ./scripts/stage1_network.sh"
        exit 2
    fi
done

# Keep a copy of the real screen output on fd 3. A trap can run while a command's
# output is sent to /dev/null; printing to fd 3 makes sure we still see its message.
exec 3>&1

restore_dmz() {
    ip -n dmz link set nic0 up 2>/dev/null
    ip -n dmz route replace default via 10.0.20.1 2>/dev/null
}
trap 'echo >&3; echo "stopped - restoring dmz" >&3; restore_dmz; exit 130' INT TERM
trap restore_dmz EXIT

# Print the state of everything on the path internet -> fw -> dmz.
state() {
    echo "      dmz nic0   : $(ip -n dmz -o link show nic0 | grep -o '<[^>]*>\|state [A-Z]*' | tr '\n' ' ')"
    echo "      fw fw-dmz  : $(ip -n fw  -o link show fw-dmz | grep -o '<[^>]*>\|state [A-Z]*' | tr '\n' ' ')"
    echo "      qdisc      : fw-dmz=$(tc -n fw qdisc show dev fw-dmz | awk '{print $2}')  nic0=$(tc -n dmz qdisc show dev nic0 | awk '{print $2}')"
    echo "      fw ARP     : $(ip -n fw neigh show 10.0.20.10 | sed 's/^$/(none)/')"
    echo "      dmz ARP    : $(ip -n dmz neigh show 10.0.20.1 | sed 's/^$/(none)/')"
    echo "      dmz routes : $(ip -n dmz route | tr '\n' ';')"
}

TRIES=20
slow=0
for i in $(seq $TRIES); do
    ip -n dmz link set nic0 down
    ip netns exec internet ping -c1 -W0.5 10.0.20.10 >/dev/null 2>&1   # same as the test: ping while down

    t0=$(date +%s%N)
    ip -n dmz link set nic0 up
    ip -n dmz route replace default via 10.0.20.1
    after_up=$(state)

    ok=no; n=0; first_err=""
    while [ $(( ($(date +%s%N) - t0) / 1000000 )) -lt 2000 ]; do
        n=$((n+1))
        out=$(ip netns exec internet ping -c1 -W0.1 10.0.20.10 2>&1)
        if [ $? -eq 0 ]; then ok=yes; break; fi
        if [ -z "$first_err" ]; then
            first_err=$(echo "$out" | grep -m1 -E 'From|Unreachable|bytes from' || echo "(no reply, no error = silent drop)")
            at_fail=$(state)
        fi
    done
    ms=$(( ($(date +%s%N) - t0) / 1000000 ))

    if [ "$ok" = yes ] && [ "$n" -eq 1 ]; then
        printf "try %2d/%d: OK  %4d ms (first ping)\n" "$i" "$TRIES" "$ms"
    else
        slow=$((slow+1))
        printf "try %2d/%d: SLOW ok=%s %4d ms, %d pings\n" "$i" "$TRIES" "$ok" "$ms" "$n"
        echo "    first failed ping said: $first_err"
        if [ "$slow" -le 3 ]; then          # full detail only for the first 3 slow tries
            echo "    state right after up:";      echo "$after_up"
            echo "    state at first failure:";    echo "$at_fail"
            echo "    state now:";                 state
        else
            echo "    fw ARP right after up: $(echo "$after_up" | grep 'fw ARP' | cut -d: -f2-)"
        fi
    fi
done

echo "================================"
echo "slow tries: $slow / $TRIES"
echo "ARP timers on fw-dmz: retrans_time_ms=$(ip netns exec fw cat /proc/sys/net/ipv4/neigh/fw-dmz/retrans_time_ms) mcast_solicit=$(ip netns exec fw cat /proc/sys/net/ipv4/neigh/fw-dmz/mcast_solicit)"

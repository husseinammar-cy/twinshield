#!/bin/bash
# stage3_suricata.sh - run Suricata inline (NFQUEUE) inside a fw namespace.
# Usage: sudo ./scripts/stage3_suricata.sh start|stop|restart|ips-off [original|twin]
#   start    : checksum fix, build active.rules, start Suricata, send traffic to queue
#   stop     : stop Suricata only. The queue stays => traffic is BLOCKED (fail-closed)
#   restart  : stop + start (use it after editing rules)
#   ips-off  : stop Suricata AND accept without IPS (back to Stage 2 behaviour)
# Optional: LOCAL_RULES=<file> to use another local rules file (Stage 3 demo).

set -e
cd "$(dirname "$0")/.."
source scripts/lab.conf
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi

ACTION="${1:-start}"
case "${2:-original}" in
    original) P="" ;;
    twin)     P="$TWIN_PREFIX" ;;
    *)        echo "Usage: $0 start|stop|restart|ips-off [original|twin]"; exit 1 ;;
esac
if [ ! -e "/run/netns/${P}fw" ]; then echo "ERROR: ${P}fw is missing. Run Stage 1 and 2 first."; exit 2; fi

LAB="$(pwd)"
DIR="$LAB/state/${P}fw"                       # logs, pid and rules of THIS Suricata
mkdir -p "$DIR"
if [ -z "$LOCAL_RULES" ]; then
    if [ -z "$P" ]; then LOCAL_RULES="$LAB/suricata/local.rules"
    else LOCAL_RULES="$DIR/local.rules"; fi    # the twin uses its own copy (Stage 5)
fi

stop_suricata() {
    pid=$(cat "$DIR/suricata.pid" 2>/dev/null || true)   # "|| true": no pid file is OK
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid"
        for i in $(seq 50); do kill -0 "$pid" 2>/dev/null || break; sleep 0.2; done
        echo "Suricata in ${P}fw stopped"
    fi
    rm -f "$DIR/suricata.pid"
}

start_suricata() {
    # 1) veth checksum fix: turn off TX checksum offload on every lab veth,
    #    so packets carry real checksums (tcpdump stops saying "incorrect").
    for dev in fw-internet fw-dmz fw-servers fw-mgmt fw-hr fw-finance fw-it; do
        ip netns exec "${P}fw" ethtool -K "$dev" tx off >/dev/null
    done
    for ns in internet hr finance it dmz servers mgmt; do
        ip netns exec "${P}${ns}" ethtool -K nic0 tx off >/dev/null
    done

    # 2) active.rules = our local rules + rules added by automation (Stage 6).
    touch "$DIR/auto.rules"
    cat "$LOCAL_RULES" "$DIR/auto.rules" > "$DIR/active.rules"

    # 3) Start Suricata in IPS mode on NFQUEUE 0, as a daemon (-D).
    #    "3>&- 4>&-" closes extra file descriptors: a daemon that keeps a pipe
    #    open would make "... | tee log" wait forever.
    rm -f "$DIR/suricata.log"
    ip netns exec "${P}fw" suricata -c "$LAB/suricata/suricata-lab.yaml" -q 0 \
        -S "$DIR/active.rules" -l "$DIR" -D --pidfile "$DIR/suricata.pid" \
        </dev/null >/dev/null 2>&1 3>&- 4>&-

    # 4) Wait until the engine is ready (max 30 s).
    for i in $(seq 60); do
        grep -q "Engine started" "$DIR/suricata.log" 2>/dev/null && break
        sleep 0.5
    done
    if ! grep -q "Engine started" "$DIR/suricata.log" 2>/dev/null; then
        echo "ERROR: Suricata did not start. Last lines of $DIR/suricata.log:"
        tail -5 "$DIR/suricata.log" 2>/dev/null
        exit 3
    fi
    echo "Suricata in ${P}fw started: $(grep -o '[0-9]* rules successfully loaded' "$DIR/suricata.log")"

    # 5) Send allowed traffic to the queue (atomic, nft -f).
    ip netns exec "${P}fw" nft -f nft/ips_on.nft
    # This is a human-approved baseline change: save the new approved hash.
    scripts/base_hash.sh "${P}fw" > "state/${P}base.sha256"
}

case "$ACTION" in
    start)   stop_suricata; start_suricata ;;
    restart) stop_suricata; start_suricata ;;
    stop)    stop_suricata
             echo "NOTE: to_ips still queues => traffic is blocked (fail-closed)." ;;
    ips-off) stop_suricata
             ip netns exec "${P}fw" nft -f nft/ips_off.nft
             scripts/base_hash.sh "${P}fw" > "state/${P}base.sha256"
             echo "IPS off in ${P}fw: allowed traffic is accepted without inspection." ;;
    *)       echo "Usage: $0 start|stop|restart|ips-off [original|twin]"; exit 1 ;;
esac

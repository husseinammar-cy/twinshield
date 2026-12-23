#!/bin/bash
# stage8_honeypot.sh - start/stop/status the DECOY honeypot servers of one network.
# Usage: sudo ./scripts/stage8_honeypot.sh start|stop|status [original|twin]
#
# Runs app/honeypot.py (a trap, fake data only) on two tempting spots:
#   dmz     10.0.20.10:2323   "legacy admin server"
#   servers 10.0.30.10:2323   "legacy admin server"
# Port 2323 is NOT the real admin shell (servers:2222) and NOT in any firewall
# allow rule, so nothing legitimate reaches it. When an attacker does, the honeypot
# logs it and blocks the source via the EXISTING quarantine set (no new rule, the
# baseline hash stays intact). Works for both the original and the twin.
set -e
cd "$(dirname "$0")/.."
source scripts/lab.conf
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi

LAB="$(pwd)"
ACTION="${1:-status}"
case "${2:-original}" in
    original) P="" ;;
    twin)     P="$TWIN_PREFIX" ;;
    *)        echo "Usage: $0 start|stop|status [original|twin]"; exit 1 ;;
esac
FW="${P}fw"
PIDS="state/${P}honeypot"
LOG="$LAB/state/honeypot.log"
PORT=2323
mkdir -p "$PIDS" state

# spot = "label ns ip"
SPOTS=("dmz ${P}dmz $IP_dmz" "servers ${P}servers $IP_servers")

start_one() {
    label="$1"; ns="$2"; ip="$3"
    [ -e "/run/netns/$ns" ] || { echo "  skip $label: namespace $ns missing"; return 0; }
    ip netns exec "$ns" python3 "$LAB/app/honeypot.py" --bind "$ip" --port "$PORT" \
        --host "$label" --fw "$FW" --log "$LOG" --lab "$LAB" \
        </dev/null >>"$PIDS/$label.out" 2>&1 3>&- 4>&- &
    echo $! > "$PIDS/$label.pid"
}

wait_ready() {  # read the honeypot's own startup line - do NOT connect (a probe would trip the trap)
    label="$1"; ns="$2"; ip="$3"; pid=$(cat "$PIDS/$label.pid" 2>/dev/null)
    for i in $(seq 40); do
        if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
            echo "  ERROR: honeypot $label died. Last log:"; tail -n 4 "$PIDS/$label.out" | sed 's/^/      /'; return 1
        fi
        if grep -q "listening on" "$PIDS/$label.out" 2>/dev/null; then
            echo "  OK   honeypot $label: $ip:$PORT ready"; return 0
        fi
        sleep 0.2
    done
    echo "  ERROR: honeypot $label did not report ready"; return 1
}

case "$ACTION" in
  start)
    echo "=== Stage 8: honeypot (${P:-original}) ==="
    rc=0
    for spot in "${SPOTS[@]}"; do set -- $spot; start_one "$1" "$2" "$3"; done
    for spot in "${SPOTS[@]}"; do set -- $spot; [ -e "/run/netns/$2" ] && { wait_ready "$1" "$2" "$3" || rc=1; }; done
    [ $rc -eq 0 ] && echo "honeypot up (log: state/honeypot.log)" || { echo "honeypot had errors"; exit 1; }
    ;;
  stop)
    for f in "$PIDS"/*.pid; do [ -e "$f" ] || continue
        kill "$(cat "$f")" 2>/dev/null && echo "stopped honeypot $(basename "$f" .pid)"; rm -f "$f"; done
    ;;
  status)
    echo "=== honeypot status (${P:-original}) ==="
    any=0
    for spot in "${SPOTS[@]}"; do set -- $spot
        pid=$(cat "$PIDS/$1.pid" 2>/dev/null || true)
        if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            echo "  ACTIVE  $1  $3:$PORT  (pid $pid)"; any=1
        else
            echo "  down    $1  $3:$PORT"
        fi
    done
    n=$( [ -f "$LOG" ] && wc -l < "$LOG" || echo 0 )
    echo "  catches logged: $n   (state/honeypot.log)"
    [ $any -eq 1 ] || echo "  (not running - start with: sudo ./scripts/stage8_honeypot.sh start ${2:-original})"
    ;;
  *) echo "Usage: $0 start|stop|status [original|twin]"; exit 1 ;;
esac

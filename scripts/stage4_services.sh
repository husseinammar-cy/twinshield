#!/bin/bash
# stage4_services.sh - start/stop the lab services of one network.
# Usage: sudo ./scripts/stage4_services.sh start|stop [original|twin]
#   fw      : helper.py      (root, unix socket)          - only path portal -> firewall
#   dmz     : portal.py      (lab_portal + AppArmor)      - port 8080
#   servers : db_service.py  (lab_db)                     - port 5432
#             http.server    (lab_files, read-only share) - port 8000
#             admin_shell.py (root, reads files AS lab_ user) - port 2222
set -e
cd "$(dirname "$0")/.."
source scripts/lab.conf
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi

ACTION="${1:-start}"
case "${2:-original}" in
    original) P="";             ROOT="$CORP_ROOT" ;;
    twin)     P="$TWIN_PREFIX"; ROOT="$TWIN_ROOT" ;;
    *)        echo "Usage: $0 start|stop [original|twin]"; exit 1 ;;
esac
PIDS="state/${P}services"
SOCK="$RUN_DIR/${P}helper.sock"
mkdir -p "$PIDS" "$RUN_DIR"

launch() {      # launch <name> <namespace> <user> <command...>
    name="$1"; ns="$2"; user="$3"; shift 3
    wrap=()
    if [ "$LAB_SANDBOX" != 1 ] && [ "$user" != root ]; then
        wrap=(setpriv --reuid "$user" --regid "$user" --init-groups)   # drop root
        [ "$name" = portal ] && wrap+=(aa-exec -p lab_portal --)        # AppArmor
    fi
    # "env -C $ROOT": run the service from a directory the lab_ user can reach.
    #   Without it the service keeps this script's CWD (~/selfheal-net under /home/kali).
    #   A dropped-privilege user (lab_files with "python3 -m http.server") must be able
    #   to resolve its CWD; /srv/corp is world-traversable (0755), the home dir may not be.
    # "3>&- 4>&-": do not leak extra file descriptors (pipes) into the daemon
    ip netns exec "$ns" env -C "$ROOT" "${wrap[@]}" "$@" </dev/null >>"$ROOT/log/$name.log" 2>&1 3>&- 4>&- &
    echo $! > "$PIDS/$name.pid"
}

stop_all() {
    for f in "$PIDS"/*.pid; do
        [ -e "$f" ] || continue
        kill "$(cat "$f")" 2>/dev/null && echo "stopped $(basename "$f" .pid)"
        rm -f "$f"
    done
    rm -f "$SOCK"
}

wait_ready() {  # wait_ready <name> <namespace> <ip> <port>  -> 0 when the port answers
    nm="$1"; ns="$2"; ip="$3"; port="$4"; pid=$(cat "$PIDS/$nm.pid" 2>/dev/null)
    for i in $(seq 50); do                               # up to ~10 s, like the ARP wait in Stage 1
        if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
            echo "  ERROR: $nm died during startup. Last lines of log/$nm.log:"
            tail -n 5 "$ROOT/log/$nm.log" | sed 's/^/      /'
            return 1
        fi
        if ip netns exec "$ns" python3 tests/tools/probe.py "$ip" "$port" 0.2 >/dev/null 2>&1; then
            echo "  OK   $nm: $ip:$port open (${i}x0.2s)"
            return 0
        fi
        sleep 0.2
    done
    echo "  ERROR: $nm did not open $ip:$port within 10 s. Last lines of log/$nm.log:"
    tail -n 5 "$ROOT/log/$nm.log" | sed 's/^/      /'
    return 1
}

start_all() {
    [ -f "$ROOT/portal/portal.db" ] || { echo "ERROR: no data in $ROOT (run stage4_data.sh / stage5)"; exit 2; }
    # the remote worker laptop: a second address in the internet namespace
    ip -n "${P}internet" -4 addr show dev nic0 | grep -q "$IP_remote/" \
        || ip -n "${P}internet" addr add "$IP_remote/24" dev nic0
    rc=0

    # helper first: the portal needs its socket to answer login. Wait for the socket.
    launch helper "${P}fw" root python3 -u "$ROOT/app/helper.py" --socket "$SOCK" --log "$ROOT/log/helper.log"
    hpid=$(cat "$PIDS/helper.pid"); for i in $(seq 50); do
        [ -S "$SOCK" ] && break
        kill -0 "$hpid" 2>/dev/null || { echo "  ERROR: helper died. Last lines of log/helper.log:"; tail -n 5 "$ROOT/log/helper.log" | sed 's/^/      /'; break; }
        sleep 0.2
    done
    [ -S "$SOCK" ] && echo "  OK   helper: socket $SOCK" || { echo "  ERROR: helper socket not created"; rc=1; }

    # each service: launch, then WAIT until its port actually answers (or report why not)
    launch portal "${P}dmz" lab_portal python3 -u "$ROOT/app/portal.py" --root "$ROOT" --helper "$SOCK" --bind "$IP_dmz"
    wait_ready portal "${P}dmz" "$IP_dmz" 8080 || rc=1
    launch db "${P}servers" lab_db python3 -u "$ROOT/app/db_service.py" --root "$ROOT"
    wait_ready db "${P}servers" "$IP_servers" 5432 || rc=1
    launch files "${P}servers" lab_files python3 -u -m http.server 8000 --bind "$IP_servers" --directory "$ROOT/share"
    wait_ready files "${P}servers" "$IP_servers" 8000 || rc=1
    launch admin "${P}servers" root python3 -u "$ROOT/app/admin_shell.py" --root "$ROOT"
    wait_ready admin "${P}servers" "$IP_servers" 2222 || rc=1
    return $rc
}

case "$ACTION" in
    start)
        stop_all
        if start_all; then echo "  all services up"; else
            echo "  SOME SERVICES FAILED TO START (see the ERROR lines above)"; exit 1
        fi ;;
    stop)  stop_all ;;
    *)     echo "Usage: $0 start|stop [original|twin]"; exit 1 ;;
esac

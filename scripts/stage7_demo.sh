#!/bin/bash
# stage7_demo.sh - get the lab ready for the demo, and check it.
#   sudo ./scripts/stage7_demo.sh build    rebuild everything (after a reboot), a few seconds
#   sudo ./scripts/stage7_demo.sh status   one screen: is everything up?
# It only calls the scripts of Stages 1-5 in order (the same commands you typed).
cd "$(dirname "$0")/.."
source scripts/lab.conf
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi

step() {        # step "title" command...   -> run it, show OK/FAILED and the time
    local t0=$(date +%s%N)                  # nanoseconds
    if "${@:2}" >>state/stage7_build.log 2>&1; then
        local ms=$(( ($(date +%s%N) - t0) / 1000000 ))
        printf "  OK      %-45s %6d ms\n" "$1" "$ms"
    else
        printf "  FAILED  %-45s (see state/stage7_build.log)\n" "$1"
        exit 1
    fi
}

build() {
    if [ -e /run/netns/fw ] || [ -e /run/netns/twin_fw ]; then
        echo "The lab already exists. For a clean rebuild run first: sudo ./cleanup.sh"
        exit 2
    fi
    mkdir -p state results; : > state/stage7_build.log
    echo "== building SelfHeal-Net (log: state/stage7_build.log) =="
    step "1 network: namespaces (original + twin)"    ./scripts/stage1_network.sh both
    step "2 firewall: lab_base + lab_auto in fw"      ./scripts/stage2_firewall.sh original
    step "3 Suricata inline in fw (fail-closed)"      ./scripts/stage3_suricata.sh start original
    step "4a fake data in /srv/corp"                  ./scripts/stage4_data.sh
    step "4b users, ACL, AppArmor, auditd"            ./scripts/stage4_host.sh
    step "4c services (helper, portal, db, files)"    ./scripts/stage4_services.sh start original
    step "5 twin = copy of the original"              ./scripts/stage5_twin.sh
    echo
    status
}

line() { printf "  %-8s %s\n" "$1" "$2"; }
yes_no() { if "${@:3}" >/dev/null 2>&1; then line OK "$1"; else line PROBLEM "$2"; BAD=1; fi; }

status() {
    BAD=0
    echo "== status =="
    n=0; for P in "" "$TWIN_PREFIX"; do for ns in $LAB_NAMESPACES; do [ -e "/run/netns/$P$ns" ] && n=$((n+1)); done; done
    [ "$n" = 16 ] && line OK "16 namespaces (8 original + 8 twin)" || { line PROBLEM "$n of 16 namespaces"; BAD=1; }
    for fw in fw twin_fw; do
        if [ -e "/run/netns/$fw" ]; then
            h=$(scripts/base_hash.sh "$fw"); saved=$(cat "state/${fw%fw}base.sha256" 2>/dev/null)
            [ "$h" = "$saved" ] && line OK "$fw baseline hash ${h:0:12} = approved" \
                                || { line PROBLEM "$fw baseline hash ${h:0:12} != approved ${saved:0:12}"; BAD=1; }
            pid=$(cat "state/$fw/suricata.pid" 2>/dev/null)
            yes_no "$fw Suricata running (pid $pid)" "$fw Suricata NOT running (traffic to_ips is dropped)" kill -0 "$pid"
        fi
    done
    for P in "" "$TWIN_PREFIX"; do
        for c in "dmz $IP_dmz 8080 portal" "servers $IP_servers 5432 db" "servers $IP_servers 8000 files" "servers $IP_servers 2222 admin"; do
            set -- $c
            [ -e "/run/netns/$P$1" ] && yes_no "${P}$4 $2:$3 open" "${P}$4 $2:$3 closed" open_port "$P$1" "$2" "$3"
        done
    done
    line INFO "fixes applied to the original: $(cat state/fw/applied.json 2>/dev/null || echo '[]')"
    if [ "$LAB_SANDBOX" != 1 ]; then
        yes_no "AppArmor lab_portal loaded" "AppArmor lab_portal not loaded" grep -q "^lab_portal " /sys/kernel/security/apparmor/profiles
        # auditd is OPTIONAL: report its state but never block READY on it.
        if auditctl -l 2>/dev/null | grep -q lab_salaries; then line OK "auditd watches present"
        else line INFO "auditd watches absent (optional feature, does not block the demo)"; fi
    fi
    [ "$BAD" = 0 ] && echo "READY for the demo" || echo "NOT READY: fix the PROBLEM lines first"
    [ "$BAD" = 0 ]
}
open_port() { ip netns exec "$1" python3 tests/tools/probe.py "$2" "$3" 1; }

case "${1:-status}" in
    build)  build ;;
    status) status ;;
    *)      echo "usage: $0 build|status"; exit 1 ;;
esac

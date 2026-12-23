#!/bin/bash
# demo_menu.sh - a numbered DEFENDER menu to drive the live demo.
# (This file did not exist before; it is new. The two scenario entries 6 and 7 are the
#  commands added for the scenarios batch - the rest just wrap the existing scripts.)
#
# Pick a number -> see what it does -> it runs. Everything is read-only or twin-only except
# "build", which (re)creates the lab. Nothing here touches the host firewall or the original
# network's rules.
set -u
cd "$(dirname "$0")"
[ "$(id -u)" -eq 0 ] || { echo "Run me with sudo."; exit 1; }

pause(){ echo; echo "(Enter to continue)"; read -r _; }

while true; do
    echo
    echo "================= SelfHeal-Net DEMO MENU ================="
    echo "   1) status        - is the lab ready? (stage7_demo status)"
    echo "   2) build         - (re)build the whole lab + twin"
    echo "   3) dashboard     - serve the SOC dashboard on http://127.0.0.1:8899"
    echo "   4) honeypot      - show honeypot catches (original + twin)"
    echo "   5) attack menu   - open the attacker menu (attack_menu.sh)"
    echo "  ---------------------------------------------------------"
    echo "   6) scenario INTERNAL  - employee 'ali' oversteps (4 steps, twin only)   [new]"
    echo "   7) scenario EXTERNAL  - outside attacker 203.0.113.66 (4 steps, twin)   [new]"
    echo "  ---------------------------------------------------------"
    echo "   x) reset twin    - flush quarantine + clean the twin"
    echo "   q) quit"
    echo -n "  choose: "; read -r c
    case "$c" in
        1) ./scripts/stage7_demo.sh status; pause ;;
        2) ./scripts/stage7_demo.sh build;  pause ;;
        3) echo "Serving on http://127.0.0.1:8899  (Ctrl-C to stop)"; python3 dashboard/dashboard.py ;;
        4) python3 selfheal/console.py honeypot status 2>/dev/null || ./scripts/stage8_honeypot.sh status twin; pause ;;
        5) ./attack_menu.sh ;;
        6) ./scripts/scenario.sh internal; pause ;;      # new: run the internal scenario
        7) ./scripts/scenario.sh external; pause ;;      # new: run the external scenario
        x) ./scripts/scenario.sh reset; pause ;;
        q|Q) exit 0 ;;
        *) echo "  ?" ;;
    esac
done

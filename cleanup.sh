#!/bin/bash
# cleanup.sh - remove ONLY what SelfHeal-Net created. Safe to run twice.
# Every step works from a FIXED list of lab names and only acts if the thing exists.
# It never touches eth0, eth1, lo, the host firewall (no nft command runs on the host),
# user kali, Docker, or any file outside /srv/corp, /srv/corp_twin, /run/selfheal
# and this project's state/ folder.
# Usage: sudo ./cleanup.sh            (results/ and state/backups/ are kept)
#        sudo ./cleanup.sh --all      (also deletes results/ and state/backups/)

cd "$(dirname "$0")"
LAB="$PWD"
source scripts/lab.conf

if [ "$(id -u)" -ne 0 ]; then
    echo "Run me with sudo."
    exit 1
fi

# --- 1) processes + namespaces (Stages 1-6) ---
# Suricata, helper, portal and the servers all run INSIDE lab namespaces,
# so "ip netns pids" finds exactly them and nothing else.
for P in "" "$TWIN_PREFIX"; do
    for ns in $LAB_NAMESPACES; do
        name="${P}${ns}"
        if [ -e "/run/netns/$name" ]; then
            pids=$(ip netns pids "$name")
            if [ -n "$pids" ]; then
                echo "stopping processes in $name:" $pids
                kill $pids 2>/dev/null
                sleep 1
                kill -9 $(ip netns pids "$name") 2>/dev/null
            fi
            # Deleting a namespace also deletes its veths, bridge and nft tables.
            ip netns delete "$name"
            echo "deleted namespace $name"
        else
            echo "skip: namespace $name does not exist"
        fi
    done
done

# --- 2) runtime folder of the helper sockets (Stage 4) ---
if [ -d "$RUN_DIR" ]; then rm -rf "$RUN_DIR"; echo "deleted $RUN_DIR"; else echo "skip: $RUN_DIR"; fi

# --- 3) auditd watches (Stages 4-5), only our keys ---
if command -v auditctl >/dev/null; then
    for w in "$CORP_ROOT/finance/salaries.csv r lab_salaries" "$CORP_ROOT/finance a lab_finance_attr" \
             "$TWIN_ROOT/finance/salaries.csv r lab_twin_salaries" "$TWIN_ROOT/finance a lab_twin_finance_attr"; do
        set -- $w
        auditctl -W "$1" -p "$2" -k "$3" 2>/dev/null && echo "removed audit watch $3" || echo "skip: audit watch $3"
    done
    if [ -e state/auditd_started_by_lab ]; then
        systemctl stop auditd 2>/dev/null || service auditd stop
        rm -f state/auditd_started_by_lab
        echo "stopped auditd (the lab had started it)"
    fi
fi

# --- 4) lab data (fake) ---
for d in "$CORP_ROOT" "$TWIN_ROOT"; do
    case "$d" in /srv/corp|/srv/corp_twin) ;; *) echo "refusing odd path $d"; exit 1 ;; esac
    if [ -d "$d" ]; then rm -rf "$d"; echo "deleted $d"; else echo "skip: $d"; fi
done

# --- 5) AppArmor profile (Stage 4) ---
if [ -e /sys/kernel/security/apparmor/profiles ] && grep -q "^lab_portal " /sys/kernel/security/apparmor/profiles 2>/dev/null; then
    apparmor_parser -R apparmor/lab_portal && echo "unloaded AppArmor profile lab_portal"
else
    echo "skip: AppArmor profile lab_portal not loaded"
fi

# --- 6) lab users and groups (fixed lists, all start with lab_) ---
for u in $LAB_USERS; do
    case "$u" in lab_*) ;; *) echo "refusing non-lab user $u"; continue ;; esac
    if getent passwd "$u" >/dev/null; then userdel "$u" && echo "deleted user $u"; else echo "skip: user $u"; fi
done
for g in $LAB_GROUPS $LAB_USERS; do          # useradd --system also made a group per user
    case "$g" in lab_*) ;; *) continue ;; esac
    if getent group "$g" >/dev/null; then groupdel "$g" 2>/dev/null && echo "deleted group $g"; fi
done

# --- 7) project state (inside this folder only) ---
if [ -d "$LAB/state" ]; then
    find "$LAB/state" -mindepth 1 -maxdepth 1 ! -name backups -exec rm -rf {} +
    echo "cleared state/ (kept state/backups)"
fi
if [ "$1" = "--all" ]; then
    rm -rf "$LAB/state/backups" "$LAB/results"
    echo "deleted state/backups and results/"
fi

echo "cleanup finished"

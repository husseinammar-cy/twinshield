#!/bin/bash
# fix_and_verify.sh - ONE command to build the whole lab on the real VM and verify it.
# Usage:  sudo ./fix_and_verify.sh
#
# What it does (nothing outside this project, /srv/corp*, /run/selfheal, the lab namespaces):
#   1. chmod o+x on the home dir so the lab_ system users can traverse to the project.
#   2. cleanup (remove any earlier lab state) so we start from a clean slate.
#   3. run_all_tests.sh: build every stage in order and run its test, print a table.
#
# It does NOT touch: eth0/eth1/lo, the host firewall, user kali's files, Docker,
# the nftables service. It does NOT auto-apply any fix to the original network
# (the Stage 6 test only exercises the twin unless you set LAB_ALLOW_ORIGINAL=1).
set -u
cd "$(dirname "$0")"
LAB="$PWD"
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo:  sudo ./fix_and_verify.sh"; exit 1; fi

echo "=============================================================="
echo " SelfHeal-Net — build and verify"
echo "=============================================================="

# --- 1) home-dir traverse (the sanctioned fix) ---
HOME_DIR="$(cd ..; pwd)"                      # parent of ~/selfheal-net, e.g. /home/kali
echo "[1/3] chmod o+x $HOME_DIR"
echo "      Why: lab_portal / lab_files / lab_db are system users with no home. A home"
echo "      dir is usually 0700, so they cannot even traverse it to resolve a working"
echo "      directory. o+x adds TRAVERSE only (not read). Reverse: chmod o-x $HOME_DIR"
chmod o+x "$HOME_DIR" || { echo "could not chmod $HOME_DIR"; exit 1; }

# --- 2) clean slate ---
echo "[2/3] cleanup (remove any earlier lab state)"
./cleanup.sh >/dev/null 2>&1
echo "      done"

# --- 3) build + test everything ---
echo "[3/3] build every stage and run its tests (this takes a few minutes)"
echo "--------------------------------------------------------------"
./run_all_tests.sh
rc=$?

echo
echo "=============================================================="
if [ "$rc" = 0 ]; then
    echo " If every stage shows 0 failed and Stage 7 is READY, the lab is"
    echo " ready for the demo."
else
    echo " A stage failed above. The full log is under results/run_all_*.log"
fi
echo
echo " The automated run never changed the original network. To see the loop"
echo " apply a fix to the ORIGINAL (it asks first, you type yes or no):"
echo "     sudo ./scripts/stage6_loop.sh"
echo " Real 4-level measurements (twin only, writes results/measurements.csv):"
echo "     sudo python3 selfheal/measure.py"
echo "=============================================================="
exit $rc

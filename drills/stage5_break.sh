#!/bin/bash
# stage5_break.sh - make the twin DIFFERENT from the original on purpose.
# Hints: drills/stage5_hints.md   Solution: drills/stage5_solution.md
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
ip netns exec twin_fw nft insert rule inet lab_base forward \
    iifname "fw-internet" oifname "fw-servers" tcp dport 2222 jump to_ips
echo "Something is wrong. Symptom: the attacker now finds OPEN paths with"
echo "move_direct (internet -> admin shell) in the twin. Is the original open too?"

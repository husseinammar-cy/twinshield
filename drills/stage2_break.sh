#!/bin/bash
# stage2_break.sh - break the Stage 2 firewall on purpose (original network only).
# Hints: drills/stage2_hints.md   Solution: drills/stage2_solution.md
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
ip netns exec fw nft add element inet lab_base role_it "{ 10.0.10.11 timeout 1h }"
echo "Something is wrong. Symptom: hr (10.0.10.11) can open servers:2222,"
echo "but nobody logged in to the portal. Find it and fix it."

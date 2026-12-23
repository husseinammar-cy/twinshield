#!/bin/bash
# stage3_break.sh - break the IPS on purpose (original network only).
# Hints: drills/stage3_hints.md   Solution: drills/stage3_solution.md
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
ip netns exec fw nft insert rule inet lab_base forward ct state established,related accept
echo "Something is wrong. Symptom: the SQL injection request to the portal"
echo "is answered again, and Suricata logs no new alert. Suricata is running."

#!/bin/bash
# stage2_firewall.sh - load the firewall into a fw namespace.
# Usage: sudo ./scripts/stage2_firewall.sh [original|twin]   (default: original)
# Only touches tables inet lab_base / inet lab_auto INSIDE the fw namespace.
# The host firewall is never touched (no "flush ruleset", no host nft at all).

set -e
cd "$(dirname "$0")/.."
source scripts/lab.conf

if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi

case "${1:-original}" in
    original) P="" ;;
    twin)     P="$TWIN_PREFIX" ;;
    *)        echo "Usage: $0 [original|twin]"; exit 1 ;;
esac

if [ ! -e "/run/netns/${P}fw" ]; then
    echo "ERROR: namespace ${P}fw is missing. Run Stage 1 first."
    exit 2
fi

echo "=== Stage 2 firewall in ${P}fw ==="

# 1) Bridge port isolation: hr, finance and it cannot talk to each other
#    directly. They can still talk to the bridge itself (the gateway).
for port in fw-hr fw-finance fw-it; do
    bridge -n "${P}fw" link set dev "$port" isolated on
done

# 2) Load the static baseline and the empty automation table (atomic: nft -f).
ip netns exec "${P}fw" nft -f nft/lab_base.nft
ip netns exec "${P}fw" nft -f nft/lab_auto_empty.nft

# 3) Remember the approved baseline hash (rules only, see scripts/base_hash.sh),
#    so normal traffic and logins do not change the hash.
mkdir -p state
scripts/base_hash.sh "${P}fw" > "state/${P}base.sha256"
echo "approved baseline hash: $(cat "state/${P}base.sha256")"

echo "=== Done ==="

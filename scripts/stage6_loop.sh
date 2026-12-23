#!/bin/bash
# stage6_loop.sh - one entry point for Stage 6.
#   sudo ./scripts/stage6_loop.sh            fresh twin + loop (asks before the ORIGINAL)
#   sudo ./scripts/stage6_loop.sh twin-only  fresh twin + loop, never touches the original
#   sudo ./scripts/stage6_loop.sh measure    the 4-level measurements -> results/measurements.csv
set -e
cd "$(dirname "$0")/.."
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
mkdir -p results
case "${1:-loop}" in
    loop)      ./scripts/stage5_twin.sh >/dev/null; python3 selfheal/loop.py ;;
    twin-only) ./scripts/stage5_twin.sh >/dev/null; python3 selfheal/loop.py --no-apply ;;
    measure)   python3 selfheal/measure.py ;;
    *)         echo "usage: $0 [loop|twin-only|measure]"; exit 1 ;;
esac

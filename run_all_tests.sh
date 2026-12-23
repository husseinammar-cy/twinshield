#!/bin/bash
# run_all_tests.sh - build every stage in order and run its test right after it.
# Prints a results table at the end. Full logs: results/run_all_<time>.log
# Usage: sudo ./cleanup.sh && sudo ./run_all_tests.sh        (~8 minutes)
# Stage 1 is tested BEFORE the firewall exists (it checks plain routing between zones).
# Stage 6 applies a verified fix to the original and then rolls it back (see its header).
cd "$(dirname "$0")"
if [ "$(id -u)" -ne 0 ]; then echo "Run me with sudo."; exit 1; fi
if [ -e /run/netns/fw ] || [ -e /run/netns/twin_fw ]; then
    echo "The lab already exists. Start clean: sudo ./cleanup.sh"
    exit 2
fi
mkdir -p results state
LOG="results/run_all_$(date +%Y%m%d-%H%M%S).log"
ROWS=()

build() {       # build "title" command...
    echo "--- build: $1" | tee -a "$LOG"
    if ! "${@:2}" >>"$LOG" 2>&1; then
        echo "BUILD FAILED: $1 (see $LOG)"; ROWS+=("$(printf '%-8s %-38s' "build" "$1 FAILED")"); table; exit 1
    fi
}
run_test() {    # run_test <stage> <test script>
    echo "--- test: stage $1 (running...)" | tee -a "$LOG"
    local t0=$SECONDS
    "$2" 2>&1 | tee -a "$LOG" | grep -E "^FAIL|^RESULT|^\[[0-9]+/[0-9]+\]" | sed 's/^/    /'
    local r=$(grep "^RESULT:" "$LOG" | tail -1)            # e.g. RESULT: 30 passed, 0 failed, 0 skipped
    local p=$(echo "$r" | grep -o '[0-9]* passed' | cut -d' ' -f1)
    local f=$(echo "$r" | grep -o '[0-9]* failed' | cut -d' ' -f1)
    local s=$(echo "$r" | grep -o '[0-9]* skipped' | cut -d' ' -f1)
    ROWS+=("$(printf '%-8s %8s %8s %8s %8s' "stage $1" "${p:-?}" "${f:-?}" "${s:-0}" "$((SECONDS - t0))s")")
}
table() {
    echo; echo "==================== RESULTS ===================="
    printf '%-8s %8s %8s %8s %8s\n' "stage" "passed" "failed" "skipped" "time"
    printf '%s\n' "${ROWS[@]}"
    echo "full log: $LOG"
}
run_test_n() { local n=$1; shift; run_test "$n" "$@"; }

build "1 network"   ./scripts/stage1_network.sh both
run_test_n 1 ./tests/stage1_test.sh
build "2 firewall"  ./scripts/stage2_firewall.sh original
run_test_n 2 ./tests/stage2_test.sh
build "3 Suricata"  ./scripts/stage3_suricata.sh start original
run_test_n 3 ./tests/stage3_test.sh
build "4 data"      ./scripts/stage4_data.sh
build "4 host"      ./scripts/stage4_host.sh
build "4 services"  ./scripts/stage4_services.sh start original
run_test_n 4 ./tests/stage4_test.sh
build "5 twin"      ./scripts/stage5_twin.sh
run_test_n 5 ./tests/stage5_test.sh
run_test_n 6 ./tests/stage6_test.sh
echo "--- stage 7: demo status" | tee -a "$LOG"
./scripts/stage7_demo.sh status 2>&1 | tee -a "$LOG" | sed 's/^/    /'
if [ "${PIPESTATUS[0]}" = 0 ]; then ROWS+=("$(printf '%-8s %8s %8s %8s %8s' "stage 7" "ready" "0" "-" "-")")
else ROWS+=("$(printf '%-8s %8s %8s %8s %8s' "stage 7" "-" "NOT READY" "-" "-")"); fi
table

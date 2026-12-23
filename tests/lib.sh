# lib.sh - small helpers shared by the stage tests (source it, do not run it).

PASS=0
FAIL=0
SKIP=0
check() {       # check "description" command...   (command must succeed)
    desc="$1"; shift
    if "$@" >/dev/null 2>&1; then echo "PASS  $desc"; PASS=$((PASS+1))
    else echo "FAIL  $desc"; FAIL=$((FAIL+1)); fi
}
check_not() {   # check_not "description" command... (command must FAIL)
    desc="$1"; shift
    if "$@" >/dev/null 2>&1; then echo "FAIL  $desc"; FAIL=$((FAIL+1))
    else echo "PASS  $desc"; PASS=$((PASS+1)); fi
}
skip() {        # skip "description" "reason"
    echo "SKIP  $1 ($2)"; SKIP=$((SKIP+1))
}
open_port() {   # open_port <namespace> <ip> <port>   -> success if TCP connects
    ip netns exec "$1" python3 tests/tools/probe.py "$2" "$3" 1
}
need_ns() {     # need_ns ns1 ns2 ...   -> stop with a clear message if missing
    for ns in "$@"; do
        if [ ! -e "/run/netns/$ns" ]; then
            echo "ERROR: namespace $ns is missing. Build the earlier stages first."
            exit 2
        fi
    done
}
STEP=0
progress() {    # progress "text"  (set STEPS before using it)
    STEP=$((STEP+1)); echo "[$STEP/$STEPS] $1 ..."
}
result() {      # print the summary line and set the exit code
    echo "================================"
    echo "RESULT: $PASS passed, $FAIL failed, $SKIP skipped"
    [ "$FAIL" -eq 0 ]
}

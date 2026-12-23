#!/bin/bash
# sandbox.sh - run a lab command inside a throw-away sandbox (no sudo needed).
# The sandbox has its own user, mount, network and PID namespaces
# (PID: when the sandbox ends, the kernel stops every process started in it):
#   /run, /srv and ./state are empty tmpfs folders that disappear at the end,
#   so nothing on the host (network, /srv, files) is changed.
# LAB_SANDBOX=1 tells the scripts to skip things that need REAL root:
#   creating Linux users, AppArmor, auditd, switching to lab_ users.
# Usage: ./tests/sandbox.sh "<commands>"
cd "$(dirname "$0")/.."
exec unshare -rnmpf --mount-proc --propagation private bash -c '
    mount -t tmpfs none /run && mkdir -p /run/netns
    mount -t tmpfs none /srv
    mount -t tmpfs none ./state
    export LAB_SANDBOX=1
    '"$1"

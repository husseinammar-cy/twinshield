#!/usr/bin/env python3
"""measure.py - REAL measurements in the twin for 4 protection levels -> results/measurements.csv

  none          : twin_fw has no nft tables at all (fw is only a router), no IPS
  firewall_only : baseline firewall, to_ips = accept (Suricata off)
  firewall_ips  : baseline firewall + Suricata (local.rules), no automatic fixes
  full_loop     : start from firewall_ips, run the self-healing loop (twin only),
                  then attack again

Columns:
  paths_open          attack paths that reached their goal
  steps_detected      steps that left evidence (Suricata / firewall drop_log / auditd)
  response_time_s     seconds from the first attack until a fix was VERIFIED in the twin
                      (empty = no automatic response at this level)
  staff_tests_failed  normal staff actions that failed

Only the TWIN is changed. At the end the twin is rebuilt from the original
(scripts/stage5_twin.sh). Usage:  sudo python3 selfheal/measure.py
"""
import csv
import json
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import detect                                    # noqa: E402
import loop                                      # noqa: E402
import staff_tests                               # noqa: E402
from common import LAB, NETS, SANDBOX, in_ns, run   # noqa: E402

TWIN = NETS["twin"]
CSV = f"{LAB}/results/measurements.csv"
FIELDS = ["run", "config", "paths_total", "paths_open", "steps_tried", "steps_detected",
          "detected", "response_time_s", "staff_tests_failed", "staff_tests_skipped", "note"]


def sh(*cmd):
    r = subprocess.run(list(cmd), cwd=LAB)        # output goes to the screen
    if r.returncode != 0:
        raise RuntimeError(f"failed: {' '.join(cmd)}")


def clean_twin_fixes():
    """No automatic fixes in the twin (lab_auto empty, auto.rules empty)."""
    run(in_ns(TWIN["fw"], "nft", "-f", f"{LAB}/nft/lab_auto_empty.nft"), check=True)
    open(f'{TWIN["state"]}/auto.rules', "w").close()
    if os.path.exists(f'{TWIN["state"]}/applied.json'):
        os.remove(f'{TWIN["state"]}/applied.json')


def set_level(level):
    if level == "none":
        run(in_ns(TWIN["fw"], "nft", "delete", "table", "inet", "lab_auto"))
        run(in_ns(TWIN["fw"], "nft", "delete", "table", "inet", "lab_base"))
    elif level == "firewall_only":
        sh("./scripts/stage3_suricata.sh", "ips-off", "twin")


def measure(level, run_id, response="", note=""):
    print(f"\n######## measuring: {level} ########", flush=True)
    if level != "full_loop":
        loop.reset_twin()               # also restarts twin Suricata (IPS on)
        set_level(level)                # then switch to the wanted level
    else:
        loop.reset_twin()
    att = loop.attack(f"m_{level}")
    op, det, tried = loop.report(att)
    st = staff_tests.run_all(TWIN)
    staff_tests.show(st)
    row = {"run": run_id, "config": level, "paths_total": len(att["paths"]), "paths_open": len(op),
           "steps_tried": len(tried), "steps_detected": len(det), "detected": "+".join(det),
           "response_time_s": response, "staff_tests_failed": len(staff_tests.failed(st)),
           "staff_tests_skipped": sum(1 for r in st if r[1] == "SKIP"), "note": note}
    return row


def main():
    run_id = time.strftime("%Y%m%d-%H%M%S")
    note = "sandbox: no real users/auditd, acl_read untestable" if SANDBOX else ""
    print("== fresh twin copy of the original ==", flush=True)
    sh("./scripts/stage5_twin.sh")
    rows = []
    try:
        for level in ("none", "firewall_only"):
            clean_twin_fixes()
            rows.append(measure(level, run_id, note=note))
            sh("./scripts/stage5_twin.sh")            # rebuild the twin between levels
        clean_twin_fixes()
        rows.append(measure("firewall_ips", run_id, note=note))
        print("\n######## running the loop (twin only) ########", flush=True)
        subprocess.run([sys.executable, f"{LAB}/selfheal/loop.py", "--no-apply"], cwd=LAB)
        result = json.load(open(f"{LAB}/state/loop_result.json"))
        resp = result["seconds"] if result["success"] else ""
        rows.append(measure("full_loop", run_id, response=resp,
                            note=(note + "; " if note else "") + "fixes=" + "+".join(result["fixes"])))
    finally:
        print("\n== restoring the twin as a copy of the original ==", flush=True)
        sh("./scripts/stage5_twin.sh")

    os.makedirs(os.path.dirname(CSV), exist_ok=True)
    new = not os.path.exists(CSV)
    with open(CSV, "a", newline="") as f:
        w = csv.DictWriter(f, fieldnames=FIELDS)
        if new:
            w.writeheader()
        w.writerows(rows)
    print(f"\n== RESULTS (also appended to {os.path.relpath(CSV, LAB)}) ==")
    print(f"{'config':<15}{'paths_open':>11}{'detected':>10}{'response_s':>12}{'staff_failed':>14}")
    for r in rows:
        print(f"{r['config']:<15}{str(r['paths_open']) + '/' + str(r['paths_total']):>11}"
              f"{str(r['steps_detected']) + '/' + str(r['steps_tried']):>10}"
              f"{str(r['response_time_s'] or '-'):>12}{r['staff_tests_failed']:>14}")


if __name__ == "__main__":
    main()

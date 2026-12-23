#!/usr/bin/env python3
"""loop.py - the self-healing loop. Run as root from ~/selfheal-net:

    sudo python3 selfheal/loop.py              # full loop, asks before touching the ORIGINAL
    sudo python3 selfheal/loop.py --no-apply   # twin only (used by measure.py)

1. attack the twin, record open paths and detected steps
2. choose the cheapest fix set that cuts the most paths (fixed templates only)
3. save state, apply in the twin, attack again, run the staff tests
4. blocked AND staff OK -> show the change, ask, apply to the original (after a save)
   otherwise -> roll back, learn (reject the fix that broke staff), try the next choice
"""
import argparse
import json
import os
import sqlite3
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import choose                                                            # noqa: E402
import control                                                           # noqa: E402
import detect                                                            # noqa: E402
import fixes                                                             # noqa: E402
import intel                                                             # noqa: E402
import staff_tests                                                       # noqa: E402
from common import LAB, NETS, base_hash, in_ns, run                      # noqa: E402

TWIN, ORIG = NETS["twin"], NETS["original"]


def say(text=""):
    print(text, flush=True)


def reset_twin():
    """Same starting point for every attack: no sessions, no counters, no lockouts."""
    for s in ("role_hr", "role_finance", "role_it", "quarantine", "drop_log"):
        run(in_ns(TWIN["fw"], "nft", "flush", "set", "inet", "lab_base", s))
    run(in_ns(TWIN["fw"], "conntrack", "-F"))
    db = sqlite3.connect(f'{TWIN["root"]}/portal/portal.db')
    db.execute("UPDATE users SET fails = 0, locked_until = 0")
    db.commit()
    fixes.restart_suricata(TWIN)          # fresh Suricata thresholds


def attack(tag):
    out = f"{LAB}/state/attack_{tag}.json"
    r = run(in_ns("twin_internet", "python3", f"{LAB}/attacker/attacker.py", "--out", out))
    if r.returncode != 0:
        raise RuntimeError("attacker failed:\n" + r.stdout + r.stderr)
    return json.load(open(out))


def report(att):
    op = [p for p in att["paths"] if p["success"]]
    det, tried, audit_ok = detect.detected(TWIN, att)
    say(f"    open paths: {len(op)} of {len(att['paths'])}")
    for p in att["paths"]:
        say(f"      {'OPEN   ' if p['success'] else 'blocked'} {p['id']:<34} "
            f"{'' if p['success'] else 'stopped at ' + str(p['stopped_at']) + ' (' + p['results'][p['stopped_at']] + ')'}")
    say(f"    detected steps: {len(det)} of {len(tried)} tried -> {', '.join(det) or 'none'}"
        f"{'' if audit_ok else '   (auditd not available here)'}")
    return op, det, tried


def staff(net):
    res = staff_tests.run_all(net)
    staff_tests.show(res)
    return res


def evaluate(ids, tag):
    """Apply ids in the twin, attack, staff tests. Returns (open_paths, staff_results, attack)."""
    reset_twin()
    fixes.apply_fixes(TWIN, ids)          # also restarts Suricata with the new rules
    att = attack(tag)
    say("    replay attack:")
    op, _, _ = report(att)
    say("    staff tests:")
    st = staff(TWIN)
    return op, st, att


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--no-apply", action="store_true", help="never touch the original")
    ap.add_argument("--approve", action="store_true",
                    help="manual mode: approval is already given (e.g. the dashboard Apply button); "
                         "skips the interactive prompt but NOT the staff-tests/rollback gate")
    ap.add_argument("--max-rounds", type=int, default=5)
    a = ap.parse_args()
    t0 = time.time()

    # ---- preflight: the twin must be a true copy ----
    if base_hash(TWIN) != base_hash(ORIG) or fixes.applied(TWIN) != fixes.applied(ORIG):
        say("STOP: the twin is not a copy of the original. Run: sudo ./scripts/stage5_twin.sh")
        sys.exit(2)
    say("== preflight: twin baseline = original baseline, same fixes applied ==")
    reset_twin()
    pre = staff_tests.run_all(TWIN)
    if staff_tests.failed(pre):
        staff_tests.show(pre)
        say("STOP: staff tests fail BEFORE any fix. The twin is unhealthy; a fix cannot be judged.")
        sys.exit(2)
    say("== preflight: staff tests pass in the twin before any fix ==")

    # ---- round 0: attack the twin as it is ----
    say("\n== ROUND 0: attack the twin as it is ==")
    reset_twin()
    att = attack("r0")
    known_open, det0, tried0 = report(att)
    if not known_open:
        say("\nNo open attack path. Nothing to fix.")
        return {"success": True, "fixes": [], "seconds": time.time() - t0}
    incident_sev = intel.max_severity(known_open)        # severity of the incident we respond to
    incident_paths = [p["id"] for p in known_open]
    say(f"    incident severity: {incident_sev}  (open paths: {', '.join(incident_paths)})")

    rejected, tried_sets, chosen = {}, set(), None
    for rnd in range(1, a.max_rounds + 1):
        options = choose.rank(known_open, fixes.TEMPLATES, rejected, tried_sets)
        say(f"\n== ROUND {rnd}: choose a fix ==")
        if rejected:
            say("    rejected: " + "; ".join(f"{k} ({v})" for k, v in rejected.items()))
        if not options:
            say("    no template set left that cuts an open path. Giving up (rolled back).")
            break
        say(choose.explain(options, len(known_open)))
        ids = options[0]["ids"]
        tried_sets.add(tuple(sorted(ids)))
        for i in ids:
            say(f"    - {i}: {fixes.BY_ID[i]['why']}")

        backup = fixes.save_state(TWIN, f"round{rnd}")
        say(f"    state saved: {os.path.relpath(backup, LAB)}")
        try:
            op, st, _ = evaluate(ids, f"r{rnd}")
        except RuntimeError as e:
            say(f"    APPLY FAILED: {e}")
            fixes.rollback(TWIN, backup)
            for i in ids:
                rejected[i] = "apply failed"
            continue
        bad = staff_tests.failed(st)
        if not op and not bad:
            say(f"    RESULT: attack blocked AND all staff tests pass -> keep {' + '.join(ids)}")
            chosen = ids
            break

        why = []
        if op:
            why.append(f"{len(op)} path(s) still open")
            for p in op:                                     # learn new open paths
                if p["id"] not in {k["id"] for k in known_open}:
                    known_open.append(p)
        if bad:
            why.append(f"{len(bad)} staff test(s) failed")
        say(f"    RESULT: {', '.join(why)} -> ROLL BACK")
        fixes.rollback(TWIN, backup)
        say("    twin rolled back (lab_auto, auto.rules, ACL restored; baseline hash checked)")

        if bad:                                              # which fix broke staff?
            culprits = ids
            if len(ids) > 1:
                culprits = []
                for i in ids:
                    b2 = fixes.save_state(TWIN, f"round{rnd}_{i}")
                    reset_twin()
                    fixes.apply_fixes(TWIN, [i])
                    alone = staff_tests.failed(staff_tests.run_all(TWIN))
                    fixes.rollback(TWIN, b2)
                    say(f"    alone {i}: {'breaks staff' if alone else 'staff OK'}")
                    if alone:
                        culprits.append(i)
            for i in culprits:
                rejected[i] = "breaks staff: " + ", ".join(n for n, _, _ in bad)

    seconds = time.time() - t0
    ctl = control.load()
    result = {"success": bool(chosen), "fixes": chosen or [], "seconds": round(seconds, 1),
              "rejected": rejected, "round0_open": len(known_open),
              "mode": ctl["mode"], "severity": incident_sev, "applied": None}
    _save_result(result)

    if not chosen:
        say(f"\nLOOP FAILED after {seconds:.0f} s: no safe fix found. The twin is rolled back.")
        if not a.no_apply:
            control.log_decision(mode=ctl["mode"], who="loop", severity=incident_sev,
                                 paths=incident_paths, fix=[], result="skipped",
                                 reason="no template set blocks the attack while keeping staff tests green")
        return result
    say(f"\n== VERIFIED IN TWIN in {seconds:.0f} s: {' + '.join(chosen)} (severity {incident_sev}) ==")
    say("The change for the ORIGINAL network would be:")
    for i in chosen:
        say("  " + fixes.describe(fixes.BY_ID[i], ORIG))
    if a.no_apply:
        say("(--no-apply: the original is NOT changed; dry run, no decision logged)")
        return result

    # ---- decide how to apply, per the SOAR control mode ----
    thr = ctl["threshold"]
    auto_act = ctl["mode"] == "auto" and intel.at_least(incident_sev, thr)
    if auto_act:
        say(f"\n[AUTO] mode=auto and severity {incident_sev} >= threshold {thr}: applying automatically.")
        _apply_to_original(chosen, "auto", ctl, incident_sev, incident_paths, result)
    else:
        if ctl["mode"] == "auto":
            say(f"\n[AUTO] mode=auto but severity {incident_sev} < threshold {thr}: asking first.")
        if a.approve:                                    # approval already given (e.g. dashboard Apply button)
            say("\n[APPROVED] applying to the original (staff-tests/rollback gate still enforced).")
            answer = "yes"
        else:
            answer = input("\nApply this change to the ORIGINAL network? Type 'yes' to apply: ").strip()
        if answer != "yes":
            say("Not applied. The original network is unchanged.")
            control.log_decision(mode=ctl["mode"], who="me", severity=incident_sev,
                                 paths=incident_paths, fix=chosen, result="skipped",
                                 reason="operator declined at the prompt")
        else:
            _apply_to_original(chosen, "me", ctl, incident_sev, incident_paths, result)
    return result


def _apply_to_original(chosen, who, ctl, severity, paths, result):
    """Apply the verified fix to the ORIGINAL, then run staff tests there.
    SAFETY: a change is NEVER kept if any staff test fails - we roll back at once,
    in manual AND in auto mode. This is the one rule mode/threshold cannot override."""
    backup = fixes.save_state(ORIG, "before_apply")
    say(f"original state saved: {os.path.relpath(backup, LAB)}")
    fixes.apply_fixes(ORIG, chosen)
    say("applied to the original. Staff tests on the ORIGINAL:")
    bad = staff_tests.failed(staff(ORIG))
    if bad:                                              # <-- hard safety gate (both modes)
        fixes.rollback(ORIG, backup)
        say("Staff tests FAILED on the original -> ROLLED BACK to the saved state (safety rule).")
        outcome = "rolled_back"
    else:
        say("Original network fixed. Staff OK.")
        outcome = "applied"
    result["applied"] = outcome == "applied"
    _save_result(result)
    control.log_decision(mode=ctl["mode"], who=who, severity=severity, paths=paths,
                         fix=chosen, result=outcome,
                         reason=("auto: severity >= threshold" if who == "auto" else "operator approved")
                                + ("" if outcome == "applied" else "; staff tests failed -> rolled back"))


def _save_result(result):
    json.dump(result, open(f"{LAB}/state/loop_result.json", "w"), indent=1)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""console.py - interactive console for the SelfHeal-Net demo.

    sudo python3 selfheal/console.py

Short, one-word commands that wrap the project's OWN scripts. Every command first
prints the real command it runs (so you can explain it to the professor), then runs
it. No logic is re-implemented here. Nothing is applied to the original network
automatically: 'heal' still asks before it touches the original, and 'quarantine'
acts on the TWIN only.

Commands: status  attack  heal  quarantine <zone>  unquarantine <zone>
          measure  firewall  help  quit
"""
import csv
import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import control                                                           # noqa: E402
import display                                                           # noqa: E402
import intel                                                             # noqa: E402
import report as reportmod                                               # noqa: E402

LAB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(LAB)

RESET = "\033[0m"; BOLD = "\033[1m"; DIM = "\033[2m"
RED = "\033[91m"; GRN = "\033[92m"; YEL = "\033[93m"; CYN = "\033[96m"; GRY = "\033[90m"; WHT = "\033[97m"


def c(s, color):
    return f"{color}{s}{RESET}"


def conf():
    """Read IP_* from scripts/lab.conf (do not duplicate the addresses here)."""
    out = subprocess.run(["bash", "-c", ". scripts/lab.conf; "
        "for v in IP_internet IP_hr IP_finance IP_it IP_dmz IP_servers IP_mgmt; do echo $v=${!v}; done"],
        capture_output=True, text=True).stdout
    return dict(line.split("=", 1) for line in out.splitlines() if "=" in line)


CONF = conf()
# zone -> (twin namespace, ip). Quarantine acts on the TWIN (safe for the demo).
ZONES = {z: (f"twin_{z}", CONF.get(f"IP_{z}", "")) for z in
         ("internet", "hr", "finance", "it", "dmz", "servers", "mgmt")}


def show(cmd):
    print(c("  $ " + cmd, GRY))


def run(cmd):
    show(cmd)
    return subprocess.run(cmd, shell=True).returncode


def cap(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout


# ---------------- commands ----------------
def cmd_status(_=None):
    run("./scripts/stage7_demo.sh status")


def cmd_firewall(_=None):
    print(c("  Live default-drop firewall (table inet lab_base, chain forward):", BOLD))
    run("ip netns exec fw nft list chain inet lab_base forward")
    print(c("\n  In plain words (who may reach the servers):", BOLD))
    for role, desc in [("role_hr", "HR sessions  -> servers tcp/8000 (file share)"),
                       ("role_finance", "Finance ses. -> servers tcp/8000,5432 (files + db)"),
                       ("role_it", "IT sessions  -> servers ALL ports (broad, on purpose)")]:
        members = cap(f"ip netns exec fw nft list set inet lab_base {role}").strip()
        active = "elements" in members
        print(f"   {c('●', GRN if active else GRY)} @{role:<13} {desc}  "
              f"{c('[active]', GRN) if active else c('[empty]', GRY)}")
    print(f"   {c('✕', RED)} internet     -> servers  DENIED (default drop)")


def cmd_attack(_=None):
    cmd = "ip netns exec twin_internet python3 attacker/attacker.py --out state/attack.json"
    show(cmd)
    subprocess.run(cmd, shell=True)
    try:
        data = json.load(open("state/attack.json"))
    except (OSError, ValueError):
        print(c("  no attack.json produced", RED)); return
    print(c("\n  ATTACK PATHS (twin only)", BOLD))
    for p in data["paths"]:
        mark = c("OPEN   ", RED + BOLD) if p["success"] else c("blocked", GRN)
        tail = "" if p["success"] else c(f"stopped at {p['stopped_at']}", GRY)
        print(f"   {mark} {p['id']:<34} {tail}")
    opened = sum(p["success"] for p in data["paths"])
    print(f"\n   {c(opened, RED if opened else GRN)} of {len(data['paths'])} paths OPEN   "
          f"(full detail: state/attack.json)")


def cmd_heal(_=None):
    print(c("  Running the self-healing loop. It verifies a fix in the TWIN and ASKS", DIM))
    print(c("  before it touches the original network.", DIM))
    show("python3 selfheal/loop.py")
    subprocess.run(["python3", "selfheal/loop.py"])


def _quar(zone, add):
    if zone not in ZONES:
        print(c(f"  unknown zone '{zone}'. Try: {', '.join(ZONES)}", RED)); return
    ns, ip = ZONES[zone]
    verb, op = ("quarantine", "add") if add else ("release", "delete")
    before = cap(f"ip netns exec {ns} python3 tests/tools/probe.py {CONF['IP_dmz']} 8080 2").strip()
    cmd = f"ip netns exec twin_fw nft {op} element inet lab_base quarantine '{{ {ip} }}'"
    if run(cmd) != 0:
        print(c(f"  ({'already quarantined' if add else 'was not quarantined'})", GRY))
    if add:
        run(f"ip netns exec twin_fw conntrack -D -s {ip} >/dev/null 2>&1 || true")
    after = cap(f"ip netns exec {ns} python3 tests/tools/probe.py {CONF['IP_dmz']} 8080 2").strip()
    print(c(f"\n  {verb} {display.zone(zone)} [{zone}] ({ip}) on the TWIN:", BOLD))
    print(f"   reach portal 8080 before: {_mark(before)}")
    print(f"   reach portal 8080 after : {_mark(after)}")
    run("ip netns exec twin_fw nft list set inet lab_base quarantine")


def _mark(probe_out):
    if "OPEN" in probe_out:
        return c("OPEN (reachable)", GRN)
    return c("BLOCKED", RED)


def cmd_quarantine(zone):
    if not zone:
        print(c("  usage: quarantine <zone>   e.g. quarantine hr", YEL)); return
    _quar(zone, add=True)


def cmd_unquarantine(zone):
    if not zone:
        print(c("  usage: unquarantine <zone>", YEL)); return
    _quar(zone, add=False)


def cmd_measure(_=None):
    path = "results/measurements.csv"
    if not os.path.exists(path):
        print(c("  no measurements yet. Run:  sudo python3 selfheal/measure.py", YEL)); return
    rows = list(csv.DictReader(open(path)))
    last = [r for r in rows if r["run"] == rows[-1]["run"]]
    print(c(f"  Measurements (run {rows[-1]['run']})", BOLD))
    print(c(f"   {'config':<15}{'paths open':>12}{'detected':>11}{'response':>11}{'staff fail':>12}", DIM))
    for r in last:
        po = f"{r['paths_open']}/{r['paths_total']}"
        det = f"{r['steps_detected']}/{r['steps_tried']}"
        resp = (r["response_time_s"] + "s") if r["response_time_s"] else "-"
        pc = RED if r["paths_open"] != "0" else GRN
        sc = RED if r["staff_tests_failed"] != "0" else GRN
        staff = r["staff_tests_failed"]
        print(f"   {r['config']:<15}{c(f'{po:>12}', pc)}{det:>11}{resp:>11}{c(f'{staff:>12}', sc)}")


def _mode_color(m):
    return (RED + BOLD) if m == "auto" else GRN


def cmd_mode(arg):
    arg = (arg or "show").strip().lower()
    if arg in ("manual", "auto"):
        control.set_mode(arg)
    elif arg != "show":
        print(c("  usage: mode [show|manual|auto]", YEL)); return
    ctl = control.load()
    print(f"  response mode : {c(ctl['mode'].upper(), _mode_color(ctl['mode']))}")
    print(f"  threshold     : {c(ctl['threshold'], YEL)}  (auto acts by itself only at/above this)")
    if ctl["mode"] == "auto":
        print(c("  AUTO: verified fixes with severity >= threshold apply to the ORIGINAL without asking.", RED))
        print(c("        Hard rule: a change is still rolled back if any staff test fails.", DIM))
    else:
        print(c("  MANUAL: the loop asks before it touches the original (default, safe).", DIM))


def cmd_threshold(arg):
    toks = (arg or "show").split()
    if toks[0].lower() == "set" and len(toks) > 1:
        toks = [toks[1]]
    if toks[0].lower() == "show":
        print(f"  severity threshold: {c(control.load()['threshold'], YEL)}   (levels: LOW < MEDIUM < HIGH)")
        return
    try:
        control.set_threshold(toks[0])
        print(f"  threshold set to {c(control.load()['threshold'], YEL)}")
    except ValueError as e:
        print(c(f"  {e}", RED))


def cmd_log(arg):
    n = int(arg) if (arg or "").isdigit() else 8
    rows = control.recent(n)
    if not rows:
        print(c("  no decisions logged yet (state/decisions.log).", YEL)); return
    print(c(f"  last {len(rows)} decisions (state/decisions.log):", BOLD))
    col_r = {"applied": GRN, "rolled_back": RED, "skipped": GRY, "verified": YEL}
    for d in rows:
        r = d.get("result", "")
        print(f"   {c(d.get('ts',''), GRY)}  {d.get('mode',''):<6} {d.get('who',''):<4} "
              f"{c(d.get('severity',''), YEL):<6} {('+'.join(d.get('fix',[])) or '-'):<28} "
              f"{c(r, col_r.get(r, WHT))}")


def cmd_panic(_=None):
    control.panic()
    print(c("  ☒ PANIC: automation stopped. mode forced to MANUAL.", RED + BOLD))
    print(c("    No fix can reach the original network without your explicit 'yes' now.", DIM))
    control.log_decision(mode="manual", who="me", severity="-", paths=[], fix=[],
                         result="skipped", reason="PANIC kill switch: automation disabled")


def cmd_honeypot(arg):
    sub = (arg or "status").split()[0].lower()
    if sub == "status":
        run("./scripts/stage8_honeypot.sh status original")
        run("./scripts/stage8_honeypot.sh status twin")
    elif sub == "log":
        path = "state/honeypot.log"
        if not os.path.exists(path):
            print(c("  no honeypot catches yet (state/honeypot.log).", YEL)); return
        rows = [json.loads(x) for x in open(path).read().splitlines() if x.strip()]
        print(c(f"  honeypot catches (last {min(len(rows),10)} of {len(rows)}):", BOLD))
        for d in rows[-10:]:
            v = d.get("verdict", "")
            cmds = " · ".join(d.get("commands", [])[:4])
            print(f"   {c(d.get('ts',''), GRY)}  {d.get('host',''):<8} "
                  f"{c(d.get('src_ip',''), RED):<16} {d.get('duration_s','')}s  "
                  f"{c(v, RED if v=='quarantined' else YEL)}  {c(cmds, DIM)}")
    else:
        print(c("  usage: honeypot [status|log]", YEL))


def cmd_report(_=None):
    path = reportmod.generate()
    print(c(f"  incident report written: {os.path.relpath(path, LAB)}", GRN))
    print(c(f"  open it in a browser:  file://{path}    (print to PDF from there)", DIM))


def cmd_help(_=None):
    print(c("""  Commands:
   status                network, firewall (policy + baseline hash), services, quarantine
   attack                run the adaptive attacker on the TWIN, show open/blocked paths + MITRE
   heal                  run the self-healing loop (obeys the response mode below)
   mode [manual|auto]    show or set the response mode (auto = apply to original by itself)
   threshold [set LVL]   show or set the severity gate for auto (LOW|MEDIUM|HIGH)
   log [n]               last n decisions from state/decisions.log
   panic                 KILL SWITCH: stop automation now, force manual
   report                write a printable incident report (HTML)
   quarantine <zone>     block a zone on the TWIN and show the effect   (hr finance it ...)
   unquarantine <zone>   release a quarantined zone on the TWIN
   honeypot [status|log] decoy admin-server trap: state + caught connections
   measure               show the results/measurements.csv table
   firewall              show the live lab_base forward rules, simplified
   help                  this list
   quit                  exit""", WHT))


COMMANDS = {"status": cmd_status, "attack": cmd_attack, "heal": cmd_heal,
            "mode": cmd_mode, "threshold": cmd_threshold, "log": cmd_log,
            "panic": cmd_panic, "report": cmd_report,
            "quarantine": cmd_quarantine, "unquarantine": cmd_unquarantine,
            "honeypot": cmd_honeypot,
            "measure": cmd_measure, "firewall": cmd_firewall, "help": cmd_help}


def banner():
    ctl = control.load()
    d = display.load()
    title = f"{d['brand']} — {d['tagline']}"
    pad = max(0, 44 - len(title))
    print(c("\n  ╔══════════════════════════════════════════════╗", CYN))
    print(c(f"  ║  {title}{' ' * pad}║", CYN + BOLD))
    print(c("  ╚══════════════════════════════════════════════╝", CYN))
    if d.get("note"):
        print(c(f"  {d['note']}", DIM))
    print(f"  response mode: {c(ctl['mode'].upper(), _mode_color(ctl['mode']))}"
          f"   threshold: {c(ctl['threshold'], YEL)}")
    print(c("  type 'help' for commands, 'quit' to exit\n", DIM))


def main():
    if os.geteuid() != 0:
        print("Run with sudo:  sudo python3 selfheal/console.py"); sys.exit(1)
    try:
        sys.stdout.reconfigure(line_buffering=True)   # keep our prints in order with subprocess output
    except AttributeError:
        pass
    banner()
    while True:
        try:
            line = input(c("selfheal> ", CYN + BOLD)).strip()
        except (EOFError, KeyboardInterrupt):
            print(); break
        if not line:
            continue
        parts = line.split()
        name = parts[0].lower()
        arg = " ".join(parts[1:]) if len(parts) > 1 else None   # full remainder (e.g. 'set LOW')
        if name in ("quit", "exit", "q"):
            break
        fn = COMMANDS.get(name)
        if fn:
            try:
                fn(arg)
            except Exception as e:                       # a demo tool must not crash on one bad command
                print(c(f"  error: {e}", RED))
        else:
            print(c(f"  unknown command '{name}' (try 'help')", YEL))
        print()
    print(c("  bye\n", DIM))


if __name__ == "__main__":
    main()

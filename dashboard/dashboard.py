#!/usr/bin/env python3
"""dashboard.py - build a READ-ONLY SOC dashboard from the REAL lab files, and serve it.

    sudo python3 dashboard/dashboard.py            # build data.json + serve http://127.0.0.1:8899
    sudo python3 dashboard/dashboard.py --build    # only write dashboard/data.json, then exit

It only READS the lab's own files and live firewall state:
    state/attack.json          the last attack run
    results/measurements.csv   the 4-level comparison
    state/base.sha256          the approved firewall baseline
    live nft (ip netns exec fw)  rules, role sessions, quarantine, applied fixes
    state/fw/suricata.pid       whether the IPS is running
The VIEW is read-only. The dashboard also exposes CONTROL BUTTONS (attack, heal,
quarantine, mode, panic) over a localhost-only POST endpoint. Those buttons do not
contain any new security logic: each one runs the project's OWN command (the same
one the console runs), so heal still goes through the loop's mode / threshold /
staff-tests / rollback gate, and quarantine still acts on the TWIN only. A button
can never apply a fix to production except through that existing gate.
"""
import csv
import functools
import json
import os
import socketserver
import subprocess
import sys
import threading
import time
from http.server import SimpleHTTPRequestHandler

LAB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HERE = os.path.join(LAB, "dashboard")
sys.path.insert(0, os.path.join(LAB, "selfheal"))
import control                                                           # noqa: E402
import display                                                           # noqa: E402
import intel                                                             # noqa: E402
PORT = 8899

# the 8 lab devices (per side). ip var resolved from scripts/lab.conf at build time.
DEVICES = [("internet", "IP_internet"), ("hr", "IP_hr"), ("finance", "IP_finance"),
           ("it", "IP_it"), ("dmz", "IP_dmz"), ("servers", "IP_servers"),
           ("mgmt", "IP_mgmt"), ("fw", "")]


def sh(cmd):
    return subprocess.run(cmd, shell=True, capture_output=True, text=True).stdout


def read_json(path, default):
    try:
        return json.load(open(path))
    except (OSError, ValueError):
        return default


def conf():
    # use bash explicitly: ${!v} indirect expansion is not supported by /bin/sh (dash) on Kali.
    out = subprocess.run(["bash", "-c", f". {LAB}/scripts/lab.conf; "
        "for v in IP_internet IP_hr IP_finance IP_it IP_dmz IP_servers IP_mgmt; do echo $v=${!v}; done"],
        capture_output=True, text=True).stdout
    return dict(line.split("=", 1) for line in out.splitlines() if "=" in line)


CONF = conf()


def succeeded(attack):
    """set of (path_id, step) that succeeded, and per-device compromise/recon."""
    ok = {}          # step -> True if it succeeded in any path
    for p in attack.get("paths", []):
        for s, r in (p.get("results") or {}).items():
            if r == "success":
                ok[s] = True
    return ok


def devices(side, attack):
    """One side's 8 devices with state (safe/recon/compromised/quarantined/attacker) + MITRE ids."""
    fw = "twin_fw" if side == "twin" else "fw"
    quarantined = set(nft_set(fw, "quarantine"))
    ok = succeeded(attack) if side == "twin" else {}      # attack runs on the twin only
    mit = attack.get("mitre", {}) if side == "twin" else {}
    disp = display.load()

    def techs(steps):
        return sorted({mit[s]["id"] for s in steps if s in mit and ok.get(s)})

    out = []
    for did, ipvar in DEVICES:
        ip = CONF.get(ipvar, "") if ipvar else ""
        label = disp["zones"].get(did, did.upper())
        state, steps = "safe", []
        if side == "twin":
            if did == "internet":
                state, steps = "attacker", ["recon"]
            elif did == "dmz" and (ok.get("sqli") or ok.get("cred_guess")):
                state, steps = "compromised", ["recon", "cred_guess", "sqli"]
            elif did == "servers" and (ok.get("move_pivot") or ok.get("move_direct") or ok.get("acl_read")):
                state, steps = "compromised", ["move_direct", "move_pivot", "acl_read"]
            elif did == "hr" and ok.get("move_pivot"):
                state, steps = "compromised", ["move_pivot"]
            elif did in ("dmz", "servers") and ok.get("recon"):
                state, steps = "recon", ["recon"]
        if ip and ip in quarantined:
            state, steps = "quarantined", steps
        out.append({"id": did, "label": label, "sub": disp["sub"].get(did, ""),
                    "ip": ip or "gateway", "state": state, "mitre": techs(steps),
                    "can_quarantine": did not in ("internet", "fw")})
    return out


def nft_set(fw, name):
    """Elements of a named set in table inet lab_base (live)."""
    out = sh(f"ip netns exec {fw} nft list set inet lab_base {name} 2>/dev/null")
    if "elements" not in out:
        return []
    inside = out.split("elements", 1)[1].split("{", 1)[1].rsplit("}", 1)[0]
    return [e.split()[0] for e in inside.split(",") if e.strip()]


def applied_fixes(fw):
    """Drop rules the self-healing loop added to table inet lab_auto (live)."""
    out = sh(f"ip netns exec {fw} nft list table inet lab_auto 2>/dev/null")
    fixes = []
    for line in out.splitlines():
        line = line.strip()
        if "comment" in line and "drop" in line:
            fixes.append(line.split('comment "')[1].rstrip('"'))
    # suricata / acl fixes are listed in the loop's applied.json
    for fid in read_json(f"{LAB}/state/fw/applied.json", []):
        if fid not in fixes:
            fixes.append(fid)
    return fixes


def measurements():
    path = f"{LAB}/results/measurements.csv"
    if not os.path.exists(path):
        return []
    rows = list(csv.DictReader(open(path)))
    if not rows:
        return []
    last = rows[-1]["run"]
    order = {"none": 0, "firewall_only": 1, "firewall_ips": 2, "full_loop": 3}
    out = [r for r in rows if r["run"] == last]
    out.sort(key=lambda r: order.get(r["config"], 9))
    return [{"config": r["config"], "paths_open": int(r["paths_open"]), "paths_total": int(r["paths_total"]),
             "steps_detected": int(r["steps_detected"]), "steps_tried": int(r["steps_tried"]),
             "staff_failed": int(r["staff_tests_failed"]),
             "response": r["response_time_s"], "note": r.get("note", "")} for r in out]


# The lab's zones. Edges are the lab's design (static rules + role sets); "active"
# means a role set currently has a logged-in member (read live).
ZONES = [
    {"id": "internet", "label": "INTERNET", "sub": "attacker 203.0.113.0/24", "role": "threat"},
    {"id": "users",    "label": "USERS",    "sub": "hr · finance · it  10.0.10.0/24", "role": "trusted"},
    {"id": "dmz",      "label": "DMZ",      "sub": "portal  10.0.20.10", "role": "edge"},
    {"id": "servers",  "label": "SERVERS",  "sub": "file + db  10.0.30.10", "role": "crown"},
    {"id": "mgmt",     "label": "MGMT",     "sub": "admin  10.0.99.0/24", "role": "admin"},
]


def build_edges(fw):
    role_hr, role_fin, role_it = nft_set(fw, "role_hr"), nft_set(fw, "role_finance"), nft_set(fw, "role_it")
    e = [
        {"from": "internet", "to": "dmz", "label": "tcp/8080", "kind": "allow", "active": True},
        {"from": "users", "to": "dmz", "label": "tcp/8080", "kind": "allow", "active": True},
        {"from": "users", "to": "servers", "label": "@role_hr 8000", "kind": "session", "active": bool(role_hr)},
        {"from": "users", "to": "servers", "label": "@role_finance 8000,5432", "kind": "session", "active": bool(role_fin)},
        {"from": "users", "to": "servers", "label": "@role_it all", "kind": "session", "active": bool(role_it)},
        {"from": "mgmt", "to": "servers", "label": "admin", "kind": "allow", "active": True},
        {"from": "internet", "to": "servers", "label": "tcp/2222", "kind": "deny", "active": False},
    ]
    return e, {"role_hr": role_hr, "role_finance": role_fin, "role_it": role_it}


def honeypot():
    """Read the decoy honeypot's live state and recent catches (read-only)."""
    def alive(pid):
        try:
            os.kill(int(pid), 0); return True
        except (OSError, ValueError):
            return False
    listeners = []
    for net, d in (("original", f"{LAB}/state/honeypot"), ("twin", f"{LAB}/state/twin_honeypot")):
        if not os.path.isdir(d):
            continue
        for fn in sorted(os.listdir(d)):
            if not fn.endswith(".pid"):
                continue
            try:
                pid = open(os.path.join(d, fn)).read().strip()
            except OSError:
                continue
            listeners.append({"host": fn[:-4], "network": net, "pid": pid, "up": alive(pid)})
    catches = []
    logp = f"{LAB}/state/honeypot.log"
    if os.path.exists(logp):
        for line in open(logp).read().splitlines():
            try:
                catches.append(json.loads(line))
            except ValueError:
                pass
    return {"active": any(x["up"] for x in listeners), "listeners": listeners,
            "count": len(catches), "catches": catches[-8:][::-1],
            "blocked": sorted({c["src_ip"] for c in catches if c.get("verdict") == "quarantined"})}


def scenario():
    """Live state of the two attack scenarios, read straight from the files scenario.sh writes."""
    last = read_json(f"{LAB}/state/scenario_last.json", {})
    runs = {}
    for nm in ("internal", "external"):
        d = read_json(f"{LAB}/state/scenario_{nm}.json", None)
        if d:
            runs[nm] = d
    return {"last": last, "runs": runs}


def build():
    fw = "fw"
    ctl = control.load()
    live_hash = sh(f"{LAB}/scripts/base_hash.sh {fw}").strip()
    approved = ""
    if os.path.exists(f"{LAB}/state/base.sha256"):
        approved = open(f"{LAB}/state/base.sha256").read().strip()
    pid = (open(f"{LAB}/state/fw/suricata.pid").read().strip()
           if os.path.exists(f"{LAB}/state/fw/suricata.pid") else "")
    suricata = bool(pid) and sh(f"kill -0 {pid} 2>/dev/null; echo $?").strip() == "0"
    edges, roles = build_edges(fw)
    attack = read_json(f"{LAB}/state/attack.json", {})
    data = {
        "generated": time.strftime("%Y-%m-%d %H:%M:%S"),
        "live": {
            "hash_ok": bool(approved) and live_hash == approved,
            "live_hash": live_hash[:16], "approved_hash": approved[:16],
            "suricata": suricata, "fixes": applied_fixes(fw),
        },
        "zones": ZONES, "edges": edges, "roles": roles,
        "quarantine": nft_set("twin_fw", "quarantine"),   # quarantine acts on the twin (console + buttons)
        "attack": attack,
        "mitre": attack.get("mitre", {}),
        "measurements": measurements(),
        "control": {**ctl, "automation": ctl["mode"] == "auto", "decisions": control.recent(5)},
        "devices": {"original": devices("original", {}), "twin": devices("twin", attack)},
        "display": display.load(),
        "job": job_state(),
        "honeypot": honeypot(),
        "scenario": scenario(),
    }
    return data


def write_data():
    out = os.path.join(HERE, "data.json")
    json.dump(build(), open(out, "w"), indent=1)
    return out


# ------------------------- control buttons (localhost only) -------------------------
# A background job tracks the one long command (attack / heal) that may be running.
_JOB = {"running": False, "name": None, "started": None, "ended": None, "rc": None, "tail": ""}
_JOB_LOCK = threading.Lock()
# zones a button may quarantine (NOT internet/fw). ip from lab.conf -> trusted, not free text.
ZONE_IPS = {z: CONF.get(f"IP_{z}", "") for z in ("hr", "finance", "it", "dmz", "servers", "mgmt")}


def job_state():
    with _JOB_LOCK:
        return dict(_JOB)


def _run_job(name, argv):
    """Run one allow-listed command in the background; refuse if one is already running."""
    with _JOB_LOCK:
        if _JOB["running"]:
            return False, "a job is already running"
        _JOB.update(running=True, name=name, started=time.time(), ended=None, rc=None, tail="")

    def worker():
        try:
            p = subprocess.run(argv, cwd=LAB, capture_output=True, text=True, timeout=600)
            tail, rc = (p.stdout + p.stderr)[-6000:], p.returncode
        except Exception as ex:                                   # noqa: BLE001
            tail, rc = f"{name} failed: {ex}", -1
        with _JOB_LOCK:
            _JOB.update(running=False, ended=time.time(), rc=rc, tail=tail)

    threading.Thread(target=worker, daemon=True).start()
    return True, f"{name} started"


def do_action(name, arg):
    """Map a button to the project's OWN command. No new security logic lives here."""
    if _JOB["running"] and name in ("attack", "heal", "apply"):
        return False, "busy: a job is already running"
    if name == "attack":                                          # twin only, always safe
        return _run_job("attack", ["ip", "netns", "exec", "twin_internet",
                                   "python3", "attacker/attacker.py", "--out", "state/attack.json"])
    if name == "heal":
        # manual => verify in the twin only (--no-apply); auto => the loop applies per its own gate.
        argv = ["python3", "selfheal/loop.py"]
        if control.load()["mode"] == "manual":
            argv.append("--no-apply")
        return _run_job("heal", argv)
    if name == "apply":                                           # manual, explicit approve to production
        if control.load()["mode"] != "manual":
            return False, "apply is for MANUAL mode (AUTO applies by itself)"
        return _run_job("apply", ["python3", "selfheal/loop.py", "--approve"])
    if name == "scenario":                                        # twin only; ends by resetting itself
        if arg not in ("internal", "external"):
            return False, "scenario must be internal or external"
        return _run_job(f"scenario-{arg}", ["scripts/scenario.sh", arg])
    if name == "mode":
        if arg not in ("manual", "auto"):
            return False, "mode must be manual or auto"
        control.set_mode(arg)
        return True, f"mode = {arg}"
    if name == "report":
        r = subprocess.run(["python3", "selfheal/report.py"], cwd=LAB, capture_output=True, text=True)
        out = (r.stdout or "").strip().splitlines()
        return r.returncode == 0, ("report written: " + (out[-1] if out else "results/incident_report.html"))
    if name == "panic":
        control.panic()
        control.log_decision(mode="manual", who="me", severity="-", paths=[], fix=[],
                             result="skipped", reason="PANIC kill switch (dashboard): automation disabled")
        return True, "PANIC: automation stopped, mode = manual"
    if name in ("quarantine", "unquarantine"):
        ip = ZONE_IPS.get(arg)
        if not ip:
            return False, f"cannot quarantine zone '{arg}'"
        op = "add" if name == "quarantine" else "delete"
        rc = subprocess.run(["ip", "netns", "exec", "twin_fw", "nft", op, "element",
                             "inet", "lab_base", "quarantine", "{ %s }" % ip],
                            capture_output=True, text=True).returncode
        if name == "quarantine":                                 # drop live conntrack so the block bites now
            subprocess.run(["ip", "netns", "exec", "twin_fw", "conntrack", "-D", "-s", ip],
                           capture_output=True, text=True)
        return True, (f"{name} {arg} on twin" if rc == 0 else
                      f"{arg} was already {'quarantined' if name == 'quarantine' else 'released'}")
    return False, f"unknown action '{name}'"


class Handler(SimpleHTTPRequestHandler):
    """GET: static files + live /data.json (read-only). POST /api/action: control buttons,
    localhost only, each running the project's own command through its existing safety gate."""
    def _local(self):
        return self.client_address[0] in ("127.0.0.1", "::1", "::ffff:127.0.0.1")

    def _json(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path in ("/data.json", "/api/data"):
            return self._json(build())
        if path == "/api/job":
            return self._json(job_state())
        super().do_GET()

    def do_POST(self):
        if not self._local():
            return self._json({"ok": False, "message": "forbidden: localhost only"}, 403)
        if self.path.split("?")[0] != "/api/action":
            return self._json({"ok": False, "message": "not found"}, 404)
        n = int(self.headers.get("Content-Length", "0") or 0)
        if n > 4096:
            return self._json({"ok": False, "message": "payload too large"}, 413)
        try:
            req = json.loads(self.rfile.read(n) or b"{}")
        except ValueError:
            return self._json({"ok": False, "message": "bad json"}, 400)
        name = str(req.get("action", ""))
        arg = req.get("arg")
        arg = str(arg) if arg is not None else None
        try:
            ok, msg = do_action(name, arg)
        except Exception as ex:                                   # noqa: BLE001
            ok, msg = False, f"error: {ex}"
        self._json({"ok": ok, "message": msg, "job": job_state()})

    def log_message(self, *a):
        pass


def main():
    if os.geteuid() != 0:
        print("Run with sudo:  sudo python3 dashboard/dashboard.py"); sys.exit(1)
    try:
        out = write_data()
        print(f"built {os.path.relpath(out, LAB)} from the real lab files")
    except OSError as ex:
        # not fatal: /data.json is rebuilt live on every request anyway.
        print(f"note: could not pre-write data.json ({ex}); serving live instead")
        if "--build" in sys.argv:
            sys.exit(1)
    if "--build" in sys.argv:
        return
    handler = functools.partial(Handler, directory=HERE)
    socketserver.TCPServer.allow_reuse_address = True
    with socketserver.TCPServer(("127.0.0.1", PORT), handler) as httpd:
        print(f"\n  SOC dashboard:  http://127.0.0.1:{PORT}\n  (read-only · live · Ctrl+C to stop)")
        try:
            httpd.serve_forever()
        except KeyboardInterrupt:
            print("\nstopped")


if __name__ == "__main__":
    main()

"""detect.py - which attack steps left evidence? (Suricata, firewall counters, auditd)

  recon       : firewall drop_log has >= 10 dropped packets from the attacker,
                or Suricata sid 1000001
  cred_guess  : Suricata sid 1000003 (alert) or 1000102 (drop)
  sqli        : Suricata sid 1000002 or 1000101
  move_direct : Suricata sid 1000004 from an internet address
  move_pivot  : Suricata sid 1000004 from a users-zone address
  acl_read    : auditd key lab_twin_salaries (or lab_salaries for the original)
"""
import json
import time
from datetime import datetime

from common import SANDBOX, in_ns, run

SID_STEP = {1000001: "recon", 1000003: "cred_guess", 1000102: "cred_guess",
            1000002: "sqli", 1000101: "sqli"}
ATTACKER = "203.0.113.66"


def suricata_steps(net, start, end):
    found = set()
    try:
        lines = open(f'{net["state"]}/eve.json').read().splitlines()
    except FileNotFoundError:
        return found
    for line in lines:
        line = line.strip()
        if not line:
            continue
        try:
            ev = json.loads(line)
        except json.JSONDecodeError:
            continue
        if ev.get("event_type") != "alert":
            continue
        t = datetime.strptime(ev["timestamp"][:26], "%Y-%m-%dT%H:%M:%S.%f").timestamp()
        if not start - 1 <= t <= end + 1:
            continue
        sid = ev["alert"]["signature_id"]
        if sid in SID_STEP:
            found.add(SID_STEP[sid])
        elif sid == 1000004:
            found.add("move_direct" if ev["src_ip"].startswith("203.0.113.") else "move_pivot")
    return found


def firewall_steps(net):
    out = run(in_ns(net["fw"], "nft", "list", "set", "inet", "lab_base", "drop_log")).stdout
    for part in out.split(","):
        if ATTACKER in part and "packets" in part:
            if int(part.split("packets")[1].split()[0]) >= 10:
                return {"recon"}
    return set()


def audit_steps(net, start):
    """Returns ({'acl_read'} or set(), available?)."""
    if SANDBOX:
        return set(), False
    key = "lab_twin_salaries" if net["P"] else "lab_salaries"
    lt = time.localtime(start)
    r = run(["ausearch", "-k", key, "-ts", time.strftime("%x", lt), time.strftime("%T", lt)])
    return ({"acl_read"} if "salaries.csv" in r.stdout else set()), r.returncode in (0, 1)


def detected(net, attack):
    """Steps the attacker TRIED (result not 'not_reached') that left evidence."""
    tried = {name for name, res in attack["steps"].items() if res.get("result") != "not_reached"}
    found = suricata_steps(net, attack["started"], attack["ended"]) | firewall_steps(net)
    audit, audit_ok = audit_steps(net, attack["started"])
    found |= audit
    return sorted(found & tried), sorted(tried), audit_ok

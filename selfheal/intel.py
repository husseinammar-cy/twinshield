"""intel.py - MITRE ATT&CK mapping and severity for the attacker's steps.

Technique ids are the real ATT&CK ids:
  recon       T1595  Active Scanning            (Reconnaissance)
  cred_guess  T1110  Brute Force                (Credential Access)
  sqli        T1190  Exploit Public-Facing App  (Initial Access)
  move_direct T1021  Remote Services            (Lateral Movement)
  move_pivot  T1021  Remote Services            (Lateral Movement)
  acl_read    T1005  Data from Local System     (Collection)

Severity (what capability the step gives the attacker):
  recon LOW · cred_guess/sqli MEDIUM · move_*/acl_read HIGH · stealing hashes HIGH
"""
LEVELS = ["LOW", "MEDIUM", "HIGH"]

TECH = {
    "recon":       ("T1595", "Active Scanning"),
    "cred_guess":  ("T1110", "Brute Force"),
    "sqli":        ("T1190", "Exploit Public-Facing Application"),
    "sqli_dump":   ("T1190", "Exploit Public-Facing Application"),
    "move_direct": ("T1021", "Remote Services"),
    "move_pivot":  ("T1021", "Remote Services"),
    "acl_read":    ("T1005", "Data from Local System"),
}
STEP_SEVERITY = {
    "recon": "LOW", "cred_guess": "MEDIUM", "sqli": "MEDIUM",
    "move_direct": "HIGH", "move_pivot": "HIGH", "acl_read": "HIGH",
}


def technique(step):
    return TECH.get(step, ("-", "-"))


def mitre_map(steps=None):
    """A {step: {id,name}} map, for attack.json / the dashboard."""
    keys = steps if steps is not None else TECH
    return {s: {"id": TECH[s][0], "name": TECH[s][1]} for s in keys if s in TECH}


def step_severity(step):
    return STEP_SEVERITY.get(step, "LOW")


def _max(sevs):
    best = "LOW"
    for s in sevs:
        if LEVELS.index(s) > LEVELS.index(best):
            best = s
    return best


def path_severity(path):
    """Severity of an open path = the most sensitive capability it actually reached."""
    if path.get("id") == "sqli_dump" and path.get("success"):
        return "HIGH"                                   # stealing password hashes
    res = path.get("results") or {}
    reached = [s for s in path.get("steps", []) if res.get(s) == "success"]
    return _max(step_severity(s) for s in reached)


def max_severity(paths):
    return _max(path_severity(p) for p in paths) if paths else "LOW"


def at_least(a, b):
    """True if severity a >= severity b."""
    return LEVELS.index(a) >= LEVELS.index(b)

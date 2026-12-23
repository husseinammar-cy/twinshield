"""control.py - SOAR control state: response mode, severity threshold, decision log.

state/mode.json      {"mode": "manual"|"auto", "threshold": "LOW"|"MEDIUM"|"HIGH"}
state/decisions.log  one JSON object per line (JSONL), appended, never rewritten

  manual  (default): the loop verifies a fix in the twin and WAITS for approval.
  auto             : the loop applies to the original by itself, but ONLY when the
                     incident severity >= threshold AND the staff tests pass.

The hard safety rule lives in loop.py: a change is NEVER kept if any staff test
fails, in either mode. 'panic' forces mode=manual (kill switch).
"""
import json
import os
import time

LAB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STATE = f"{LAB}/state"
MODE_FILE = f"{STATE}/mode.json"
DEC_LOG = f"{STATE}/decisions.log"
LEVELS = ["LOW", "MEDIUM", "HIGH"]
DEFAULT = {"mode": "manual", "threshold": "HIGH"}


def load():
    try:
        d = json.load(open(MODE_FILE))
        if not isinstance(d, dict):
            d = {}
    except (OSError, ValueError):
        d = {}
    out = {**DEFAULT, **d}
    if out["mode"] not in ("manual", "auto"):
        out["mode"] = "manual"
    if out["threshold"] not in LEVELS:
        out["threshold"] = "HIGH"
    return out


def save(d):
    os.makedirs(STATE, exist_ok=True)
    json.dump(d, open(MODE_FILE, "w"), indent=1)
    return d


def set_mode(mode):
    if mode not in ("manual", "auto"):
        raise ValueError("mode must be manual or auto")
    d = load(); d["mode"] = mode
    return save(d)


def set_threshold(level):
    level = level.upper()
    if level not in LEVELS:
        raise ValueError("threshold must be LOW, MEDIUM or HIGH")
    d = load(); d["threshold"] = level
    return save(d)


def panic():
    """Kill switch: stop all automation now."""
    d = load(); d["mode"] = "manual"
    return save(d)


def log_decision(**entry):
    e = {"ts": time.strftime("%Y-%m-%d %H:%M:%S"), **entry}
    os.makedirs(STATE, exist_ok=True)
    with open(DEC_LOG, "a") as f:
        f.write(json.dumps(e) + "\n")
    return e


def recent(n=5):
    if not os.path.exists(DEC_LOG):
        return []
    out = []
    for line in open(DEC_LOG).read().splitlines()[-n:]:
        try:
            out.append(json.loads(line))
        except ValueError:
            pass
    return out

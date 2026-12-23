"""common.py - shared names and tiny helpers for the self-healing loop."""
import json
import os
import subprocess

LAB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))   # ~/selfheal-net
SANDBOX = os.environ.get("LAB_SANDBOX") == "1"

# The two networks. Everything the loop touches is chosen from here.
NETS = {
    "twin":     {"P": "twin_", "fw": "twin_fw", "root": "/srv/corp_twin",
                 "state": f"{LAB}/state/twin_fw", "hash": f"{LAB}/state/twin_base.sha256"},
    "original": {"P": "",      "fw": "fw",      "root": "/srv/corp",
                 "state": f"{LAB}/state/fw",      "hash": f"{LAB}/state/base.sha256"},
}


def run(cmd, check=False, **kw):
    """Run a command (list), return CompletedProcess with text output."""
    r = subprocess.run(cmd, capture_output=True, text=True, **kw)
    if check and r.returncode != 0:
        raise RuntimeError(f"command failed: {' '.join(cmd)}\n{r.stderr.strip()}")
    return r


def in_ns(ns, *cmd):
    """Same as typing: ip netns exec <ns> <cmd...>"""
    return ["ip", "netns", "exec", ns, *cmd]


def base_hash(net):
    return run([f"{LAB}/scripts/base_hash.sh", net["fw"]], check=True).stdout.strip()


def approved_hash(net):
    return open(net["hash"]).read().strip()


def seed():
    return json.load(open(f"{LAB}/app/seed_users.json"))

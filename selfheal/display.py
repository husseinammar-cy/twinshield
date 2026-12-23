"""display.py - the demo "skin". Reads config/display_names.json so the dashboard,
report and console can show bank-style names. DISPLAY LAYER ONLY: it changes no
namespace, IP, firewall rule or security logic. If the file is missing, falls back
to the plain lab names, so nothing breaks.
"""
import json
import os

LAB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FILE = f"{LAB}/config/display_names.json"
DEFAULT = {
    "brand": "SELFHEAL-NET", "tagline": "Self-Healing Security",
    "note": "", "data_label": "salaries.csv", "data_note": "fake lab data",
    "zones": {"internet": "INTERNET", "hr": "HR", "finance": "FINANCE", "it": "IT",
              "dmz": "PORTAL / DMZ", "servers": "SERVERS", "mgmt": "MGMT", "fw": "FIREWALL"},
    "sub": {},
}


def load():
    try:
        d = json.load(open(FILE))
        if not isinstance(d, dict):
            d = {}
    except (OSError, ValueError):
        d = {}
    out = {**DEFAULT, **d}
    out["zones"] = {**DEFAULT["zones"], **(d.get("zones") or {})}
    out["sub"] = {**DEFAULT["sub"], **(d.get("sub") or {})}
    return out


def zone(z):
    return load()["zones"].get(z, z.upper())

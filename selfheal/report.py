#!/usr/bin/env python3
"""report.py - build a printable HTML incident report from the last attack + decisions.

    python3 selfheal/report.py            # writes results/incident_report.html

Reads only: state/attack.json, state/loop_result.json, state/decisions.log, state/mode.json.
Pure view. Open the file in a browser and print to PDF.
"""
import html
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import control                                                           # noqa: E402
import display                                                           # noqa: E402
import intel                                                             # noqa: E402

LAB = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _load(path, default):
    try:
        return json.load(open(path))
    except (OSError, ValueError):
        return default


def e(s):
    return html.escape(str(s))


def generate(out=None):
    out = out or f"{LAB}/results/incident_report.html"
    attack = _load(f"{LAB}/state/attack.json", {})
    loopres = _load(f"{LAB}/state/loop_result.json", {})
    ctl = control.load()
    disp = display.load()
    brand, tagline = disp["brand"], disp["tagline"]
    decisions = control.recent(50)
    paths = attack.get("paths", [])
    mitre = attack.get("mitre", {})
    open_paths = [p for p in paths if p.get("success")]
    sev = intel.max_severity(open_paths)
    fixes = loopres.get("fixes", [])
    when = time.strftime("%Y-%m-%d %H:%M:%S")

    rows = ""
    for p in paths:
        badge = ('<span class="b open">OPEN</span>' if p.get("success")
                 else '<span class="b block">BLOCKED</span>')
        tags = " ".join(sorted({mitre[s]["id"] for s in p.get("steps", []) if s in mitre}))
        stop = "" if p.get("success") else f'stopped at {e(p.get("stopped_at"))}'
        rows += (f"<tr><td>{badge}</td><td class=mono>{e(p['id'])}</td>"
                 f"<td>{e(p.get('goal',''))}</td><td class=mono>{e(tags)}</td>"
                 f"<td>{e(intel.path_severity(p))}</td><td>{stop}</td></tr>")

    dec_rows = ""
    for d in reversed(decisions):
        res = d.get("result", "")
        cls = {"applied": "ok", "rolled_back": "bad", "skipped": "mut", "verified": "warn"}.get(res, "")
        dec_rows += (f"<tr><td class=mono>{e(d.get('ts',''))}</td><td>{e(d.get('mode',''))}</td>"
                     f"<td>{e(d.get('who',''))}</td><td>{e(d.get('severity',''))}</td>"
                     f"<td class=mono>{e(' + '.join(d.get('fix',[])) or '-')}</td>"
                     f"<td class='{cls}'>{e(res)}</td><td>{e(d.get('reason',''))}</td></tr>")
    if not dec_rows:
        dec_rows = '<tr><td colspan=7 class=mut>no decisions recorded yet</td></tr>'

    mitre_rows = "".join(
        f"<tr><td class=mono>{e(v['id'])}</td><td>{e(v['name'])}</td><td class=mono>{e(k)}</td></tr>"
        for k, v in mitre.items())

    doc = f"""<!DOCTYPE html><html lang=en><head><meta charset=utf-8>
<title>{e(brand)} incident report {when}</title>
<style>
  body{{font:14px/1.5 -apple-system,Segoe UI,Roboto,Helvetica,Arial,sans-serif;color:#1a2230;max-width:900px;margin:32px auto;padding:0 24px}}
  h1{{font-size:22px;margin:0 0 2px}} h2{{font-size:15px;margin:28px 0 8px;border-bottom:2px solid #e3e8ef;padding-bottom:5px;letter-spacing:.02em}}
  .sub{{color:#6a7a8d;font-size:13px}} .mono{{font-family:ui-monospace,Menlo,Consolas,monospace;font-size:12.5px}}
  table{{border-collapse:collapse;width:100%;margin-top:6px}} th,td{{text-align:left;padding:7px 9px;border-bottom:1px solid #e9edf3;vertical-align:top}}
  th{{font-size:11px;letter-spacing:.08em;text-transform:uppercase;color:#7a8aa0}}
  .cards{{display:flex;gap:14px;flex-wrap:wrap;margin-top:8px}}
  .card{{flex:1;min-width:150px;border:1px solid #e3e8ef;border-radius:8px;padding:12px 14px}}
  .card .k{{font-size:11px;letter-spacing:.08em;text-transform:uppercase;color:#7a8aa0}} .card .v{{font-size:20px;font-weight:700;margin-top:3px}}
  .b{{font-size:11px;font-weight:700;padding:2px 8px;border-radius:4px}} .open{{background:#fde8ea;color:#c0283a}} .block{{background:#e6f7ef;color:#1b865a}}
  .ok{{color:#1b865a}} .bad{{color:#c0283a}} .warn{{color:#b5850f}} .mut{{color:#9aa7b8}}
  .sev-HIGH{{color:#c0283a;font-weight:700}} .sev-MEDIUM{{color:#b5850f;font-weight:700}} .sev-LOW{{color:#1b865a;font-weight:700}}
  footer{{margin-top:34px;color:#9aa7b8;font-size:12px;border-top:1px solid #e9edf3;padding-top:10px}}
  @media print{{body{{margin:0}} .card{{break-inside:avoid}}}}
</style></head><body>
<h1>{e(brand)} &mdash; Incident Report</h1>
<div class=sub>{e(tagline)} &middot; generated {e(when)} &middot; attack namespace <span class=mono>{e(attack.get('namespace','-'))}</span> &middot; scope: DIGITAL TWIN (isolated)</div>
<div class=sub style="color:#b5850f">{e(disp.get('note',''))}</div>

<h2>Executive summary</h2>
<div class=cards>
  <div class=card><div class=k>Incident severity</div><div class="v sev-{e(sev)}">{e(sev)}</div></div>
  <div class=card><div class=k>Open paths found</div><div class=v>{len(open_paths)} / {len(paths)}</div></div>
  <div class=card><div class=k>Response mode</div><div class=v>{e(ctl['mode'].upper())}</div></div>
  <div class=card><div class=k>Fixes applied</div><div class=v>{len(fixes)}</div></div>
</div>
<p>An adaptive attacker was run against the isolated twin. It opened
<b>{len(open_paths)}</b> of <b>{len(paths)}</b> attack paths (max severity <b class="sev-{e(sev)}">{e(sev)}</b>).
The self-healing loop then chose the cheapest fix set that blocks the open paths while all staff
tests keep passing: <b class=mono>{e(' + '.join(fixes) or 'none')}</b>.
The original network was changed only according to the control mode, and only after the staff tests
passed on it (otherwise it is rolled back automatically).</p>

<h2>Attack paths &amp; MITRE ATT&amp;CK</h2>
<table><tr><th>Status</th><th>Path</th><th>Goal</th><th>ATT&amp;CK</th><th>Severity</th><th>Note</th></tr>
{rows or '<tr><td colspan=6 class=mut>no attack recorded</td></tr>'}</table>

<h2>Techniques observed</h2>
<table><tr><th>ID</th><th>Technique</th><th>Step</th></tr>{mitre_rows or '<tr><td colspan=3 class=mut>none</td></tr>'}</table>

<h2>Decision timeline</h2>
<table><tr><th>Time</th><th>Mode</th><th>By</th><th>Sev</th><th>Fix</th><th>Result</th><th>Reason</th></tr>
{dec_rows}</table>

<footer>{e(brand)} security lab &middot; {e(disp.get('data_note','fake lab data'))} &middot; this report is generated from the project's own files and is read-only.</footer>
</body></html>"""
    os.makedirs(os.path.dirname(out), exist_ok=True)
    open(out, "w").write(doc)
    return out


if __name__ == "__main__":
    print(generate())

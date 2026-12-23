"""fixes.py - the ONLY fixes the loop may use (fixed templates), plus save/apply/rollback.

Three kinds, all of them can only make things STRICTER:
  nft      : one "drop" rule in table inet lab_auto (never in lab_base)
  suricata : one "drop" rule in auto.rules
  acl      : remove one ACL entry (setfacl -x)
Cost: nft rule = 1, ACL removal = 1, Suricata rule = 2 (every packet is inspected,
and a content rule has more false-positive risk).
"cuts" = attack steps that this fix should stop (used to predict; the replay proves it).
"""
import json
import os
import shutil
import time

from common import LAB, base_hash, approved_hash, in_ns, run

TEMPLATES = [
    {"id": "NFT_BLOCK_INTERNET_PORTAL", "type": "nft", "cost": 1,
     "cuts": ["recon", "cred_guess", "sqli"],
     "nft": 'iifname "fw-internet" ip daddr 10.0.20.10 tcp dport 8080 drop',
     "why": "nobody on the internet can reach the portal"},
    {"id": "NFT_BLOCK_USERS_ADMIN", "type": "nft", "cost": 1,
     "cuts": ["move_pivot"],
     "nft": 'iifname "br-users" ip daddr 10.0.30.10 tcp dport 2222 drop',
     "why": "the users zone cannot open the admin shell"},
    {"id": "SUR_SQLI_STRONG", "type": "suricata", "cost": 2,
     "cuts": ["sqli"],
     "rule": 'drop http any any -> $DMZ_NET 8080 (msg:"AUTO SQLi union..select any separator"; '
             'flow:to_server,established; http.uri; content:"select"; nocase; '
             'pcre:"/union[\\s\\S]{0,40}select/i"; classtype:web-application-attack; sid:1000101; rev:1;)',
     "why": "blocks UNION ... SELECT with spaces, comments or newlines between"},
    {"id": "SUR_BRUTE_DROP", "type": "suricata", "cost": 2,
     "cuts": ["cred_guess"],
     "rule": 'drop http any any -> $DMZ_NET 8080 (msg:"AUTO login brute force"; '
             'flow:to_server,established; http.method; content:"POST"; http.uri; content:"/login"; '
             'detection_filter:track by_src, count 3, seconds 60; classtype:attempted-user; sid:1000102; rev:1;)',
     "why": "drops the 4th+ login POST from one source within 60 s"},
    {"id": "ACL_REMOVE_SVC_SALARIES", "type": "acl", "cost": 1,
     "cuts": ["acl_read"],
     "acl_user": "lab_svc_report", "acl_file": "finance/salaries.csv",
     "why": "the report account does not need salaries.csv"},
]
BY_ID = {t["id"]: t for t in TEMPLATES}


# ---------------- what a fix looks like (shown to the human) ----------------
def describe(fix, net):
    if fix["type"] == "nft":
        return f'nft (table inet lab_auto, chain forward): {fix["nft"]}'
    if fix["type"] == "suricata":
        return f'suricata auto.rules: {fix["rule"]}'
    return f'setfacl -x u:{fix["acl_user"]} {net["root"]}/{fix["acl_file"]}'


# ---------------- applied list (which templates are active in a network) ----------------
def applied(net):
    path = f'{net["state"]}/applied.json'
    return json.load(open(path)) if os.path.exists(path) else []


def render_lab_auto(ids):
    """Build the whole lab_auto table as ONE file (loaded atomically with nft -f)."""
    rules = [f'        {BY_ID[i]["nft"]} comment "{i}"' for i in ids if BY_ID[i]["type"] == "nft"]
    return "\n".join(["destroy table inet lab_auto",
                      "table inet lab_auto {",
                      "    chain forward {",
                      "        type filter hook forward priority -10; policy accept;",
                      *rules,
                      "    }",
                      "}", ""])


def validate_lab_auto(text):
    """Every rule line must be a template rule that ends in drop. Nothing else."""
    allowed = {f'{t["nft"]} comment "{t["id"]}"' for t in TEMPLATES if t["type"] == "nft"}
    frame = {"destroy table inet lab_auto", "table inet lab_auto {", "chain forward {",
             "type filter hook forward priority -10; policy accept;", "}", ""}
    for line in (l.strip() for l in text.splitlines()):
        if line in frame:
            continue
        if line not in allowed or not line.split(" comment ")[0].endswith("drop"):
            raise RuntimeError(f"validator refused nft line: {line}")


# ---------------- save / rollback ----------------
def save_state(net, label):
    """Copy everything a fix can change into state/backups/<time>_<fw>_<label>/."""
    d = f'{LAB}/state/backups/{time.strftime("%Y%m%d-%H%M%S")}_{net["fw"]}_{label}'
    os.makedirs(d, exist_ok=True)
    dump = run(in_ns(net["fw"], "nft", "-s", "list", "table", "inet", "lab_auto"), check=True).stdout
    open(f"{d}/lab_auto.nft", "w").write("destroy table inet lab_auto\n" + dump)
    for name in ("auto.rules", "applied.json"):
        src = f'{net["state"]}/{name}'
        if os.path.exists(src):
            shutil.copy(src, f"{d}/{name}")
    acl = run(["getfacl", "-p", f'{net["root"]}/finance/salaries.csv'])
    open(f"{d}/acl.txt", "w").write(acl.stdout)
    return d


def rollback(net, backup):
    """Put back exactly what save_state saved (nft atomically with nft -f)."""
    run(in_ns(net["fw"], "nft", "-f", f"{backup}/lab_auto.nft"), check=True)
    for name in ("auto.rules", "applied.json"):
        dst = f'{net["state"]}/{name}'
        if os.path.exists(f"{backup}/{name}"):
            shutil.copy(f"{backup}/{name}", dst)
        elif os.path.exists(dst):
            os.remove(dst)
    if open(f"{backup}/acl.txt").read().strip():
        run(["setfacl", f"--restore={backup}/acl.txt"])
    restart_suricata(net)
    check_baseline(net)


# ---------------- apply ----------------
def check_baseline(net):
    now, ok = base_hash(net), approved_hash(net)
    if now != ok:
        raise RuntimeError(f'baseline of {net["fw"]} changed! {now[:12]} != approved {ok[:12]}')


def restart_suricata(net):
    which = "twin" if net["P"] else "original"
    run([f"{LAB}/scripts/stage3_suricata.sh", "restart", which], check=True)


def apply_fixes(net, ids):
    """Apply a set of template ids ON TOP of what is already applied."""
    check_baseline(net)                                      # before
    new = applied(net) + [i for i in ids if i not in applied(net)]
    # nft: render, validate, load atomically
    text = render_lab_auto(new)
    validate_lab_auto(text)
    path = f'{net["state"]}/lab_auto.nft'
    open(path, "w").write(text)
    run(in_ns(net["fw"], "nft", "-f", path), check=True)
    # suricata: auto.rules = all applied suricata templates
    rules = [BY_ID[i]["rule"] for i in new if BY_ID[i]["type"] == "suricata"]
    open(f'{net["state"]}/auto.rules', "w").write("\n".join(rules) + ("\n" if rules else ""))
    # acl
    for i in ids:
        f = BY_ID[i]
        if f["type"] == "acl":
            run(["setfacl", "-x", f'u:{f["acl_user"]}', f'{net["root"]}/{f["acl_file"]}'], check=True)
    json.dump(new, open(f'{net["state"]}/applied.json', "w"))
    restart_suricata(net)
    check_baseline(net)                                      # after: lab_base untouched

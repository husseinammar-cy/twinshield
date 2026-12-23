"""choose.py - pick the cheapest set of fixes that cuts the most open attack paths.

For every set of 1..3 templates (not rejected, not already tried):
  cut      = open paths that contain a step this set "cuts"
  cost     = sum of template costs
  earliest = for each cut path, the position of the first step that is cut
             (smaller = the attacker is stopped earlier), summed
Order: most paths cut, then lowest cost, then earliest cut, then name.
There are only 5 templates (31 sets), so we simply try them all.

Self test (no network needed):  python3 selfheal/choose.py
"""
from itertools import combinations


def score(combo, open_paths):
    cuts = {s for t in combo for s in t["cuts"]}
    cut, earliest = [], 0
    for p in open_paths:
        hits = [i for i, step in enumerate(p["steps"]) if step in cuts]
        if hits:
            cut.append(p["id"])
            earliest += min(hits)
    return {"ids": [t["id"] for t in combo], "cut": cut, "cost": sum(t["cost"] for t in combo),
            "earliest": earliest}


def rank(open_paths, templates, rejected=(), tried=()):
    usable = [t for t in templates if t["id"] not in rejected]
    options = []
    for size in (1, 2, 3):
        for combo in combinations(usable, size):
            s = score(combo, open_paths)
            if s["cut"] and tuple(sorted(s["ids"])) not in tried:
                options.append(s)
    options.sort(key=lambda s: (-len(s["cut"]), s["cost"], s["earliest"], s["ids"]))
    return options


def explain(options, n_open, top=5):
    lines = [f"  {'fixes':<52} {'cuts':>6} {'cost':>5} {'earliest':>9}"]
    for s in options[:top]:
        lines.append(f"  {' + '.join(s['ids']):<52} {len(s['cut'])}/{n_open:<4} {s['cost']:>5} {s['earliest']:>9}")
    if options:
        b = options[0]
        lines.append(f"  CHOSEN: {' + '.join(b['ids'])} -> cuts {len(b['cut'])} of {n_open} open paths "
                     f"at cost {b['cost']} (no cheaper set cuts as many; ties go to the earliest cut)")
    return "\n".join(lines)


if __name__ == "__main__":
    # Self test with the paths we EXPECT on the real VM (pivot + ACL paths open).
    import sys
    sys.path.insert(0, __file__.rsplit("/", 1)[0])
    from fixes import TEMPLATES
    paths = [{"id": "cred_guess>move_pivot>acl_read", "steps": ["recon", "cred_guess", "move_pivot", "acl_read"]},
             {"id": "sqli>move_pivot>acl_read", "steps": ["recon", "sqli", "move_pivot", "acl_read"]},
             {"id": "sqli_dump", "steps": ["recon", "sqli"]}]
    r1 = rank(paths, TEMPLATES)
    print("round 1:\n" + explain(r1, 3))
    assert r1[0]["ids"] == ["NFT_BLOCK_INTERNET_PORTAL"], r1[0]
    r2 = rank(paths, TEMPLATES, rejected={"NFT_BLOCK_INTERNET_PORTAL"})
    print("round 2 (portal block rejected: breaks remote staff):\n" + explain(r2, 3))
    assert r2[0]["ids"] == ["NFT_BLOCK_USERS_ADMIN", "SUR_SQLI_STRONG"], r2[0]
    r3 = rank(paths, TEMPLATES, rejected={"NFT_BLOCK_INTERNET_PORTAL", "NFT_BLOCK_USERS_ADMIN"})
    print("round 3 (admin block rejected: breaks IT staff):\n" + explain(r3, 3))
    assert r3[0]["ids"] == ["SUR_SQLI_STRONG", "ACL_REMOVE_SVC_SALARIES"], r3[0]
    print("choose.py self test OK")

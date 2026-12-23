"""staff_tests.py - normal staff actions. A fix is only good if ALL of these still pass.
A test checks the ACTION (read the file, query the db), not what the portal says,
so it is also correct when there is no firewall at all.

Each test returns (name, status, detail) with status PASS / FAIL / SKIP.
They use the same commands as the manual: curl, line_client.py, setpriv.
Run alone:  sudo python3 selfheal/staff_tests.py twin
"""
import os
import sys
import tempfile

from common import LAB, NETS, SANDBOX, in_ns, run, seed

sys.path.insert(0, f"{LAB}/app")
from labauth import totp   # noqa: E402

PORTAL = "http://10.0.20.10:8080"
USERS = {u["username"]: u for u in seed()["portal_users"]}


def curl(ns, *args):
    return run(in_ns(ns, "curl", "-s", "-m", "5", *args)).stdout


def login(ns, user, jar, extra=()):
    u = USERS[user]
    return curl(ns, *extra, "-c", jar, "--data-urlencode", f"user={user}",
                "--data-urlencode", f"password={u['password']}",
                "--data-urlencode", f"otp={totp(u['totp']) if u['totp'] else ''}", f"{PORTAL}/login")


def logout(ns, jar):
    curl(ns, "-b", jar, "-X", "POST", f"{PORTAL}/logout")


def line_client(ns, *lines):
    return run(in_ns(ns, "python3", f"{LAB}/tests/tools/line_client.py", "10.0.30.10", *lines)).stdout


def run_all(net):
    P, results = net["P"], []
    jar = tempfile.mktemp(prefix="staff_", dir=f"{LAB}/state")

    def record(name, ok, detail):
        results.append((name, "PASS" if ok else "FAIL", detail.strip().replace("\n", " | ")[:90]))

    # 1) HR employee: login, read the HR handbook on the file share, logout
    out = login(f"{P}hr", "hr1", jar)
    files = curl(f"{P}hr", "http://10.0.30.10:8000/hr/handbook.txt") if out.startswith("OK user=") else ""
    logout(f"{P}hr", jar)
    record("hr1: login + read handbook", "handbook" in files, out or "no answer")

    # 2) Finance employee: login, query the database service
    out = login(f"{P}finance", "fin1", jar)
    rows = line_client(f"{P}finance", "5432", "SUMMARY") if out.startswith("OK user=") else ""
    logout(f"{P}finance", jar)
    record("fin1: login + db SUMMARY", "2026-Q1" in rows, out or "no answer")

    # 3) IT helpdesk: login, admin shell from the IT workstation
    out = login(f"{P}it", "it1", jar)
    shell = line_client(f"{P}it", "2222", f"LOGIN it1 {USERS['it1']['password']}", "WHOAMI") if out.startswith("OK user=") else ""
    logout(f"{P}it", jar)
    record("it1: login + admin shell", "lab_it1" in shell, shell or out or "no answer")

    # 4) Remote employee from the internet: portal login works
    out = login(f"{P}internet", "remote1", jar, extra=("--interface", "203.0.113.50"))
    record("remote1: portal login from internet", out.startswith("OK user=remote1"), out or "no answer")

    # 5) Normal directory search (no false positive from SQLi rules)
    out = curl(f"{P}hr", f"{PORTAL}/search?q=Ali")
    record("hr: directory search 'Ali'", "Ali Hassan" in out, out or "no answer")

    # 6) Report job: lab_svc_report reads the finance summary (needs real users)
    if SANDBOX:
        results.append(("report job reads summary.csv", "SKIP", "needs real lab users"))
    else:
        r = run(["setpriv", "--reuid", "lab_svc_report", "--regid", "lab_svc_report", "--init-groups",
                 "cat", f"{net['root']}/finance/summary.csv"])
        record("report job reads summary.csv", r.returncode == 0 and "quarter" in r.stdout, r.stderr or "ok")

    if os.path.exists(jar):
        os.remove(jar)
    return results


def failed(results):
    return [r for r in results if r[1] == "FAIL"]


def show(results):
    for name, status, detail in results:
        print(f"    {status}  {name:<38} {detail if status != 'PASS' else ''}")


if __name__ == "__main__":
    show(run_all(NETS[sys.argv[1] if len(sys.argv) > 1 else "twin"]))

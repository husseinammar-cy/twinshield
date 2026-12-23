#!/usr/bin/env python3
"""honeypot.py - a DECOY "legacy admin / backup server". A trap, not a real service.

    ip netns exec dmz python3 app/honeypot.py --bind 10.0.20.10 --port 2323 \
        --host dmz --fw fw --log /abs/state/honeypot.log

No legitimate client is ever pointed at it, so ANY connection is treated as an
attacker. For each connection it:
  * answers with a realistic banner + login prompt + a fake shell with DECOY files
    (backup_config, db_credentials.old) whose contents are obviously-fake demo data,
  * records the session to the honeypot log as JSONL
    (time, host, src ip/port, commands, duration),
  * when the session ends, QUARANTINES the source IP using the lab's OWN mechanism
    (the existing `quarantine` set in table inet lab_base of the fw namespace) - the
    exact same set the console/dashboard use. It adds NO firewall rule and never edits
    lab_base's rules, so the baseline hash is untouched.

Safety: it gives NO real access (everything is canned text), serves only fake data,
and never quarantines the safe addresses (the fw gateways / the mgmt SOC host).
"""
import argparse
import json
import os
import socket
import subprocess
import threading
import time

BANNER = """\r
*************************************************************\r
*   CORP LEGACY ADMIN SERVER  (maintenance interface)      *\r
*   AUTHORIZED PERSONNEL ONLY - activity is monitored      *\r
*************************************************************\r
"""

# decoy files - obviously fake demo content, no real secrets.
DECOYS = {
    "backup_config": "# admin backup config (LEGACY)\nadmin_user=root\nadmin_pass=Password123!\n"
                     "backup_target=10.0.30.10:/var/backups\n# TODO: decommission this host\n",
    "db_credentials.old": "# OLD database credentials - rotate!\nhost=10.0.30.10\nport=5432\n"
                          "db=corp\nuser=db_admin\npass=corp_db_2019\n",
    "README.txt": "Legacy admin jump box. Decommission pending (ticket OPS-4412).\n"
                  "Do not expose to the internet.\n",
}
DECOY_LS = "  backup_config\n  db_credentials.old\n  README.txt\n"


def safe_set(fw, lab):
    """IPs the honeypot must never quarantine (avoid locking out the SOC / gateways)."""
    out = subprocess.run(["bash", "-c", f". {lab}/scripts/lab.conf; echo $IP_mgmt"],
                         capture_output=True, text=True).stdout.strip()
    keep = {out} if out else set()
    keep.update({"", "127.0.0.1"})
    return keep


def quarantine(ip, fw):
    """Block the source using the lab's existing quarantine set (no new rule)."""
    r = subprocess.run(["ip", "netns", "exec", fw, "nft", "add", "element",
                        "inet", "lab_base", "quarantine", "{ %s timeout 30m }" % ip],
                       capture_output=True, text=True)
    return r.returncode == 0


def log_session(logpath, rec):
    os.makedirs(os.path.dirname(logpath), exist_ok=True)
    with open(logpath, "a") as f:
        f.write(json.dumps(rec) + "\n")


def handle(conn, addr, args, keep):
    conn.settimeout(45)
    src_ip, src_port = addr[0], addr[1]
    t0 = time.time()
    cmds = []
    try:
        conn.sendall(BANNER.encode())
        conn.sendall(b"login: ")
        try:
            user = conn.recv(256).decode("latin-1").strip()
        except socket.timeout:
            user = ""
        conn.sendall(b"Password: ")
        try:
            conn.recv(256)
        except socket.timeout:
            pass
        cmds.append("login:" + (user or "<none>"))
        conn.sendall(("\r\nWelcome to corp-adm01 (legacy). Type 'help'.\r\n").encode())
        while True:
            conn.sendall(b"corp-adm01$ ")
            try:
                line = conn.recv(512).decode("latin-1").strip()
            except socket.timeout:
                break
            if not line:
                if _peer_gone(conn):
                    break
                continue
            cmds.append(line)
            low = line.lower()
            if low in ("exit", "quit", "logout"):
                conn.sendall(b"logout\r\n"); break
            elif low in ("help", "?"):
                conn.sendall(b"commands: ls, cat <file>, whoami, id, uname, exit\r\n")
            elif low == "ls" or low.startswith("ls "):
                conn.sendall(DECOY_LS.encode())
            elif low == "whoami":
                conn.sendall(b"root\r\n")
            elif low == "id":
                conn.sendall(b"uid=0(root) gid=0(root) groups=0(root)\r\n")
            elif low.startswith("uname"):
                conn.sendall(b"Linux corp-adm01 4.19.0 #1 SMP x86_64 GNU/Linux\r\n")
            elif low.startswith("cat "):
                name = line[4:].strip().split("/")[-1]
                conn.sendall((DECOYS.get(name, "cat: %s: No such file or directory\r\n" % name)
                             .replace("\n", "\r\n")).encode())
            else:
                conn.sendall(("%s: command not found\r\n" % line.split()[0]).encode())
            if len(cmds) > 100:
                break
    except OSError:
        pass
    finally:
        try:
            conn.close()
        except OSError:
            pass
    dur = round(time.time() - t0, 1)
    blocked = False
    if src_ip not in keep:
        blocked = quarantine(src_ip, args.fw)
    rec = {"ts": time.strftime("%Y-%m-%d %H:%M:%S"), "host": args.host, "fw": args.fw,
           "src_ip": src_ip, "src_port": src_port, "commands": cmds,
           "duration_s": dur, "verdict": "quarantined" if blocked else "logged"}
    log_session(args.log, rec)
    print(f"honeypot[{args.host}]: {src_ip}:{src_port} {len(cmds)} cmd(s) {dur}s "
          f"-> {'QUARANTINED' if blocked else 'logged'}", flush=True)


def _peer_gone(conn):
    try:
        conn.setblocking(False)
        d = conn.recv(1, socket.MSG_PEEK)
        conn.setblocking(True)
        return d == b""
    except BlockingIOError:
        conn.setblocking(True)
        return False
    except OSError:
        return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bind", required=True)
    ap.add_argument("--port", type=int, default=2323)
    ap.add_argument("--host", required=True, help="display label, e.g. dmz or servers")
    ap.add_argument("--fw", required=True, help="firewall namespace: fw or twin_fw")
    ap.add_argument("--log", required=True, help="absolute path to the honeypot JSONL log")
    ap.add_argument("--lab", default=os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    args = ap.parse_args()

    keep = safe_set(args.fw, args.lab)
    keep.add(args.bind)                    # never quarantine the host the trap runs on
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        s.bind((args.bind, args.port))
    except OSError as e:
        print(f"honeypot: cannot bind {args.bind}:{args.port} ({e})", flush=True)
        raise SystemExit(1)
    s.listen(8)
    print(f"honeypot[{args.host}]: listening on {args.bind}:{args.port}, fw={args.fw}", flush=True)
    while True:
        try:
            conn, addr = s.accept()
        except OSError:
            continue
        threading.Thread(target=handle, args=(conn, addr, args, keep), daemon=True).start()


if __name__ == "__main__":
    main()

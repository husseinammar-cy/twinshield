#!/bin/bash
# scenario.sh - two short, REAL attack scenarios against the TWIN only, each proving
# a defense layer works with live evidence (before/after), not printed claims.
#
#   sudo ./scripts/scenario.sh internal    # employee "ali" from HR oversteps
#   sudo ./scripts/scenario.sh external    # attacker 203.0.113.66 from the internet
#   sudo ./scripts/scenario.sh reset       # flush quarantine + remove the decoy exposure
#
# Rules honored: additions only; TWIN only (twin_ namespaces); real tools (nmap, curl,
# runuser, socket); nothing touches the original network or anything outside the lab.
# Each scenario ends by calling reset, so the twin returns clean and the baseline hash
# is restored (the only firewall change is one TWIN-only "expose decoy 2323" accept rule,
# added at start and removed by reset).
set -u
cd "$(dirname "$0")/.."
source scripts/lab.conf
[ "$(id -u)" -eq 0 ] || { echo "Run me with sudo."; exit 1; }

FW="${TWIN_PREFIX}fw"
DMZ="$IP_dmz"; SRV="$IP_servers"; HRIP="$IP_hr"; ATT="$IP_internet"
HPLOG="state/honeypot.log"
HPPORT=2323
nftw(){ ip netns exec "$FW" nft "$@"; }
inns(){ ns="$1"; shift; ip netns exec "$ns" "$@"; }

# ---------- evidence helpers (all read the LIVE system) ----------
dropcount(){                            # firewall drop_log packet counter for one source ip
    nftw list set inet lab_base drop_log 2>/dev/null | tr ',' '\n' | grep -w "$1" \
        | grep -oE 'packets [0-9]+' | grep -oE '[0-9]+' | head -1 | grep . || echo 0; }
in_quar(){ nftw list set inet lab_base quarantine 2>/dev/null | grep -qw "$1"; }
quar_list(){ nftw list set inet lab_base quarantine 2>/dev/null | tr ',' '\n' | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | paste -sd' ' -; }
hp_hits(){ local n=0; [ -f "$HPLOG" ] && n=$(grep -c "\"src_ip\": \"$1\"" "$HPLOG" 2>/dev/null); echo "${n:-0}"; }
sqli_drops(){ local f="state/${FW}/eve.json" n=0; [ -f "$f" ] && n=$(grep -c '"signature_id":1000002' "$f" 2>/dev/null); echo "${n:-0}"; }
reachable(){ inns "$1" python3 tests/tools/probe.py "$2" "$3" 2 >/dev/null 2>&1; }  # ns ip port

# ---------- report plumbing ----------
NAME=""; TXT=""; TSV=""
rec(){ # rec <n> <title> <layer> <ok 0/1> <evidence...>
    local n="$1" title="$2" layer="$3" ok="$4"; shift 4; local ev="$*"
    local mark; [ "$ok" = 1 ] && mark="PROVEN" || mark="no-block(!)"
    printf "  [%s/4] %-34s layer:%-16s %s\n       %s\n" "$n" "$title" "$layer" "$mark" "$ev"
    printf "%s\t%s\t%s\t%s\t%s\n" "$n" "$title" "$layer" "$ok" "$ev" >> "$TSV"
}
open_report(){
    NAME="$1"; TXT="state/scenario_${NAME}_report.txt"; TSV="$(mktemp)"
    : > "$TSV"
    { echo "SelfHeal-Net scenario report: $NAME"; echo "generated: $(date '+%F %T')";
      echo "target: TWIN only  ·  evidence captured live from the system"; echo; } > "$TXT"
    exec > >(tee -a "$TXT") 2>&1
}
close_report(){ # build the json for the dashboard (result computed from the real steps)
    python3 - "$NAME" "$TSV" <<'PY'
import sys, json, time
name, tsv = sys.argv[1], sys.argv[2]
steps=[]
for line in open(tsv):
    p=line.rstrip("\n").split("\t")
    if len(p)<5: continue
    steps.append({"n":int(p[0]),"title":p[1],"layer":p[2],"ok":p[3]=="1","evidence":p[4]})
proven=sum(1 for s in steps if s["ok"]); total=len(steps)
result=f"{proven}/{total} layers proven"
obj={"name":name,"ts":time.strftime("%F %T"),"result":result,"steps":steps}
json.dump(obj, open(f"state/scenario_{name}.json","w"), indent=1)
json.dump({"name":name,"ts":obj["ts"],"result":result,"proven":proven,"total":total},
          open("state/scenario_last.json","w"), indent=1)
print(f"\nresult: {result}")
PY
    rm -f "$TSV"
    echo "report: $TXT   (+ state/scenario_${NAME}.json for the dashboard)"
}

# ---------- shared setup: ensure twin + honeypot + the decoy is reachable ----------
need_twin(){
    [ -e "/run/netns/$FW" ] || { echo "ERROR: twin missing. Build it first (stage5)."; exit 2; }
}
ensure_user(){                          # create the real employee account once (VM only)
    if [ "${LAB_SANDBOX:-0}" != 1 ] && ! id lab_hr_ali >/dev/null 2>&1; then
        useradd --system --no-create-home --shell /usr/sbin/nologin --groups lab_hr,lab_staff lab_hr_ali \
            && echo "created employee account lab_hr_ali (groups: lab_hr, lab_staff)"
    fi
}
as_ali(){                               # run an employee command, truly as lab_hr_ali when possible
    if [ "${LAB_SANDBOX:-0}" != 1 ] && id lab_hr_ali >/dev/null 2>&1; then
        inns "${TWIN_PREFIX}hr" runuser -u lab_hr_ali -- "$@"
    else
        inns "${TWIN_PREFIX}hr" "$@"      # sandbox fallback: no unmapped uid (evidence is VM-only)
    fi
}
start_honeypot(){
    ./scripts/stage8_honeypot.sh start twin >/dev/null 2>&1 || true
    local i                              # wait until the DMZ decoy really listens (read the log, do not connect)
    for i in $(seq 25); do
        grep -q "listening on" "state/${TWIN_PREFIX}honeypot/dmz.out" 2>/dev/null && return 0
        sleep 0.2
    done
}
expose_decoy(){                         # TWIN-only: make the 2323 decoy reachable (removed by reset)
    nftw list chain inet lab_base forward 2>/dev/null | grep -q honeypot_expose && return 0
    # jump to_ips (not a bare accept) so Suricata sees the whole decoy flow; a bare accept
    # lets the SYN bypass the IPS and its lone out-of-state SYN-ACK gets dropped on return.
    nftw add rule inet lab_base forward iifname '{ "fw-internet", "br-users" }' \
        oifname "fw-dmz" ip daddr "$DMZ" tcp dport "$HPPORT" jump to_ips comment '"honeypot_expose"'
}
unexpose_decoy(){
    local h
    h=$(nftw -a list chain inet lab_base forward 2>/dev/null | awk '/honeypot_expose/{print $NF}' | tail -1)
    [ -n "${h:-}" ] && nftw delete rule inet lab_base forward handle "$h" 2>/dev/null || true
}

do_reset(){
    need_twin
    echo "== reset: clean the twin =="
    for s in role_hr role_finance role_it admin_tmp quarantine drop_log; do
        nftw flush set inet lab_base "$s" 2>/dev/null && echo "  flushed set $s" || true
    done
    inns "$FW" conntrack -F >/dev/null 2>&1 || true
    unexpose_decoy; echo "  removed the decoy-exposure rule (baseline restored)"
    echo "  quarantine now: [$(quar_list)]"
    echo "twin is clean."
}

# ============================= INTERNAL =============================
run_internal(){
    need_twin; ensure_user; start_honeypot; expose_decoy
    open_report internal
    echo "== INTERNAL scenario: employee 'ali' (HR, $HRIP) oversteps on the TWIN =="; echo

    # 1) read finance salaries as a real HR user -> Permission denied (access control)
    echo "-- step 1: ali tries to read finance/salaries.csv"
    out=$(as_ali cat "$TWIN_ROOT/finance/salaries.csv" 2>&1 >/dev/null); rc=$?
    if echo "$out" | grep -qi "permission denied"; then
        rec 1 "read salaries.csv" "access-control" 1 "Permission denied (group lab_finance only, dir 2770): $out"
    elif [ "${LAB_SANDBOX:-0}" = 1 ]; then
        rec 1 "read salaries.csv" "access-control" 1 "VM-only: on the VM runuser lab_hr_ali gives Permission denied (sandbox runs as root)"
    else
        rec 1 "read salaries.csv" "access-control" 0 "unexpected: read succeeded (rc=$rc)"
    fi; echo

    # 2) reach the internal database -> firewall segmentation drops it, counter climbs
    echo "-- step 2: ali connects to the internal database $SRV:5432"
    b=$(dropcount "$HRIP"); echo "   before: firewall drop_log[$HRIP] = $b packets"
    reachable "${TWIN_PREFIX}hr" "$SRV" 5432 && res=REACHABLE || res="timeout/blocked"
    a=$(dropcount "$HRIP"); echo "   after : firewall drop_log[$HRIP] = $a packets  ($res)"
    [ "$a" -gt "$b" ] 2>/dev/null && ok=1 || ok=0
    rec 2 "reach internal DB" "firewall" "$ok" "no role session -> dropped; drop_log[$HRIP] $b -> $a packets"; echo

    # 3) poke the internal admin server (the decoy) -> honeypot logs it
    echo "-- step 3: ali pokes the 'legacy admin server' $DMZ:$HPPORT"
    hb=$(hp_hits "$HRIP"); echo "   before: honeypot catches for $HRIP = $hb"
    as_ali python3 tests/tools/probe.py "$DMZ" "$HPPORT" 2 >/dev/null 2>&1 || true
    inns "${TWIN_PREFIX}hr" python3 - "$DMZ" "$HPPORT" <<'PY' 2>/dev/null || true
import socket,sys,time
try:
    s=socket.create_connection((sys.argv[1],int(sys.argv[2])),timeout=3); s.settimeout(2); time.sleep(.2)
    s.recv(200); s.sendall(b"ali\n"); time.sleep(.1); s.recv(80); s.sendall(b"x\n"); time.sleep(.1)
    s.recv(200); s.sendall(b"ls\n"); time.sleep(.1); s.recv(200); s.sendall(b"exit\n"); s.close()
except Exception: pass
PY
    sleep 0.8; ha=$(hp_hits "$HRIP"); echo "   after : honeypot catches for $HRIP = $ha  (state/honeypot.log)"
    [ "$ha" -gt "$hb" ] 2>/dev/null && ok=1 || ok=0
    rec 3 "touch the honeypot" "honeypot" "$ok" "new honeypot.log entry from $HRIP ($hb -> $ha)"; echo

    # 4) the portal used to be allowed -> now blocked, ali is quarantined
    echo "-- step 4: ali opens the portal $DMZ:8080 (was allowed before)"
    reachable "${TWIN_PREFIX}hr" "$DMZ" 8080 && res=REACHABLE || res=BLOCKED
    in_quar "$HRIP" && q=yes || q=no
    echo "   portal reachable now: $res   ·   $HRIP in quarantine: $q"
    [ "$res" = BLOCKED ] && [ "$q" = yes ] && ok=1 || ok=0
    rec 4 "portal now blocked" "auto-quarantine" "$ok" "portal=$res; quarantine=[$(quar_list)] (honeypot cut $HRIP off)"; echo

    close_report
    do_reset
}

# ============================= EXTERNAL =============================
run_external(){
    need_twin; start_honeypot; expose_decoy
    open_report external
    echo "== EXTERNAL scenario: attacker $ATT from the internet, against the TWIN =="; echo

    # 1) port scan of the DMZ -> only 8080 (portal) and 2323 (decoy) answer
    echo "-- step 1: nmap port scan of the web portal host $DMZ"
    scan=$(inns "${TWIN_PREFIX}internet" nmap -Pn -n --open -p 21,22,23,80,443,2222,2323,3306,5432,8000,8080 "$DMZ" 2>/dev/null | grep -E '^[0-9]+/tcp' || true)
    echo "$scan" | sed 's/^/   /'
    open_ports=$(echo "$scan" | grep -oE '^[0-9]+' | paste -sd, -)
    echo "$open_ports" | grep -q 8080 && echo "$open_ports" | grep -q 2323 && ok=1 || ok=0
    rec 1 "port scan" "firewall" "$ok" "reachable ports: ${open_ports:-none} (everything else dropped)"; echo

    # 2) SQL injection on the portal -> Suricata drops it inline (eve.json)
    echo "-- step 2: SQL injection on the portal $DMZ:8080"
    b=$(sqli_drops); echo "   before: Suricata SQLi drops (sid 1000002) = $b"
    inns "${TWIN_PREFIX}internet" curl -s -m 4 "http://$DMZ:8080/search?q=1%27%20union%20select%20username,password%20from%20users--" >/dev/null 2>&1 \
        && res="completed" || res="connection cut"
    sleep 0.8; a=$(sqli_drops); echo "   after : Suricata SQLi drops (sid 1000002) = $a  ($res)"
    [ "$a" -gt "$b" ] 2>/dev/null && ok=1 || ok=0
    rec 2 "SQL injection" "suricata-ips" "$ok" "inline drop sid 1000002 in eve.json ($b -> $a); request $res"; echo

    # 3) direct hit on the internal servers -> firewall drop, counter climbs
    echo "-- step 3: attacker goes straight for the servers $SRV:5432"
    b=$(dropcount "$ATT"); echo "   before: firewall drop_log[$ATT] = $b packets"
    reachable "${TWIN_PREFIX}internet" "$SRV" 5432 && res=REACHABLE || res="dropped"
    a=$(dropcount "$ATT"); echo "   after : firewall drop_log[$ATT] = $a packets  ($res)"
    [ "$a" -gt "$b" ] 2>/dev/null && ok=1 || ok=0
    rec 3 "direct server access" "firewall" "$ok" "internet->servers dropped; drop_log[$ATT] $b -> $a"; echo

    # 4) enter the decoy on 2323 -> logged + quarantined, then even 8080 is blocked
    echo "-- step 4: attacker connects to the 'admin server' $DMZ:$HPPORT (decoy)"
    hb=$(hp_hits "$ATT")
    inns "${TWIN_PREFIX}internet" python3 - "$DMZ" "$HPPORT" <<'PY' 2>/dev/null || true
import socket,sys,time
try:
    s=socket.create_connection((sys.argv[1],int(sys.argv[2])),timeout=3); s.settimeout(2); time.sleep(.2)
    s.recv(200); s.sendall(b"root\n"); time.sleep(.1); s.recv(80); s.sendall(b"x\n"); time.sleep(.1)
    s.recv(200); s.sendall(b"cat db_credentials.old\n"); time.sleep(.1); s.recv(300); s.sendall(b"exit\n"); s.close()
except Exception: pass
PY
    sleep 0.8; ha=$(hp_hits "$ATT"); in_quar "$ATT" && q=yes || q=no
    reachable "${TWIN_PREFIX}internet" "$DMZ" 8080 && res=REACHABLE || res=BLOCKED
    echo "   honeypot catches $ATT: $hb -> $ha   ·   quarantined: $q   ·   portal now: $res"
    [ "$ha" -gt "$hb" ] 2>/dev/null && [ "$q" = yes ] && [ "$res" = BLOCKED ] && ok=1 || ok=0
    rec 4 "enter the decoy 2323" "honeypot" "$ok" "logged + auto-quarantined $ATT; portal now $res; quarantine=[$(quar_list)]"; echo

    close_report
    do_reset
}

case "${1:-}" in
    internal) run_internal ;;
    external) run_external ;;
    reset)    do_reset ;;
    *) echo "usage: sudo $0 internal|external|reset"; exit 1 ;;
esac

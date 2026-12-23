#!/bin/bash
# attack_menu.sh - a numbered ATTACKER menu for the live demo.
# Pick a number -> see the title, an Arabic note and the exact command -> press Enter to run it.
# It holds only the 8 attacker steps (4 internal employee + 4 external attacker).
#
# Everything here hits the TWIN only (twin_ namespaces). The original network is never touched.
# For steps 3/4/5/8 the decoy must be up: pick [p] prepare first, and [x] reset when you finish.
set -u
cd "$(dirname "$0")"
source scripts/lab.conf
[ "$(id -u)" -eq 0 ] || { echo "Run me with sudo."; exit 1; }
HR="${TWIN_PREFIX}hr"; NET="${TWIN_PREFIX}internet"; FW="${TWIN_PREFIX}fw"
DMZ="$IP_dmz"; SRV="$IP_servers"

run_cmd(){ echo; echo "    \$ $1"; echo "    (Enter = run, Ctrl-C = back)"; read -r _; eval "$1"; echo; echo "    --- done ---"; }
employee(){ if id lab_hr_ali >/dev/null 2>&1; then ip netns exec "$HR" runuser -u lab_hr_ali -- "$@"; else ip netns exec "$HR" "$@"; fi; }

poke_decoy(){  # a tiny real client that logs in and runs a command, from namespace $1
    ip netns exec "$1" python3 - "$DMZ" 2323 "$2" <<'PY'
import socket,sys,time
try:
    s=socket.create_connection((sys.argv[1],int(sys.argv[2])),timeout=3); s.settimeout(2); time.sleep(.2)
    print("   banner:", s.recv(200).decode(errors="replace").strip())
    s.sendall(sys.argv[3].encode()+b"\n"); time.sleep(.1); s.recv(80)
    s.sendall(b"x\n"); time.sleep(.1); print("   prompt:", s.recv(200).decode(errors="replace").strip())
    s.sendall(b"cat db_credentials.old\n"); time.sleep(.1); print("   loot :", s.recv(300).decode(errors="replace").strip())
    s.sendall(b"exit\n"); s.close()
except Exception as e: print("   (connection:", e, ")")
PY
}

prepare(){
    echo ">> starting the twin decoy and exposing port 2323 (twin only)..."
    ./scripts/stage8_honeypot.sh start twin >/dev/null 2>&1 || true
    for i in $(seq 25); do grep -q "listening on" "state/${TWIN_PREFIX}honeypot/dmz.out" 2>/dev/null && break; sleep 0.2; done
    ip netns exec "$FW" nft list chain inet lab_base forward 2>/dev/null | grep -q honeypot_expose || \
      ip netns exec "$FW" nft add rule inet lab_base forward iifname '{ "fw-internet", "br-users" }' \
        oifname "fw-dmz" ip daddr "$DMZ" tcp dport 2323 jump to_ips comment '"honeypot_expose"'
    echo ">> ready."
}

# ---- the 8 attacker steps ----
step(){
    case "$1" in
    1) echo "[INTERNAL 1] HR employee 'ali' tries to read finance salaries"
       echo "    AR: موظّف الـ HR يحاول يقرأ رواتب قسم المالية (مو من حقّه) -> Permission denied"
       run_cmd "cat $TWIN_ROOT/finance/salaries.csv  (as lab_hr_ali)"; echo "(run above as the employee)"
       employee cat "$TWIN_ROOT/finance/salaries.csv" ;;
    2) echo "[INTERNAL 2] ali connects straight to the internal database"
       echo "    AR: ali يحاول يتصل بقاعدة البيانات الداخلية بدون صلاحية -> الجدار يسقطه (timeout)"
       run_cmd "ip netns exec $HR python3 tests/tools/probe.py $SRV 5432 3  (as employee)"
       employee python3 tests/tools/probe.py "$SRV" 5432 3 || echo "   blocked (timeout) - as expected" ;;
    3) echo "[INTERNAL 3] ali pookes the 'legacy admin server' (the decoy)"
       echo "    AR: ali يلمس سيرفر الأدمن القديم -> هذا فخ (honeypot): ينكتب بالسجلّ ويتعزل"
       echo "    cmd: connect to $DMZ:2323 as the employee and log in"; read -r _; poke_decoy "$HR" ali ;;
    4) echo "[INTERNAL 4] ali opens the web portal (used to be allowed)"
       echo "    AR: ali يفتح البوابة -> بعد ما لمس الفخ صار معزول، فالبوابة انحجبت عليه"
       run_cmd "ip netns exec $HR python3 tests/tools/probe.py $DMZ 8080 3  (as employee)"
       employee python3 tests/tools/probe.py "$DMZ" 8080 3 || echo "   blocked - ali is quarantined" ;;
    5) echo "[EXTERNAL 1] attacker $IP_internet scans the web portal host"
       echo "    AR: المهاجم يفحص المنافذ -> يطلع بس 8080 (البوابة) و2323 (الطُعم)، الباقي مسقط"
       run_cmd "ip netns exec $NET nmap -Pn -n --open -p 21,22,23,80,443,2222,2323,3306,5432,8000,8080 $DMZ" ;;
    6) echo "[EXTERNAL 2] SQL injection against the portal"
       echo "    AR: حقن SQL على البوابة -> Suricata يقطع الاتصال inline ويكتب drop بـ eve.json"
       run_cmd "ip netns exec $NET curl -s -m 4 \"http://$DMZ:8080/search?q=1%27%20union%20select%20username,password%20from%20users--\"" ;;
    7) echo "[EXTERNAL 3] attacker goes straight for the internal servers"
       echo "    AR: المهاجم يروح مباشرة لسيرفرات الداخل -> الجدار يسقط والعدّاد يزيد"
       run_cmd "ip netns exec $NET python3 tests/tools/probe.py $SRV 5432 3" ;;
    8) echo "[EXTERNAL 4] attacker enters the decoy on port 2323"
       echo "    AR: المهاجم يدخل الطُعم على 2323 -> ينكتب بالفخ ويتعزل، وحتى 8080 ينحجب عليه بعدها"
       echo "    cmd: connect to $DMZ:2323 from the internet and log in"; read -r _; poke_decoy "$NET" root ;;
    esac
}

while true; do
    echo
    echo "=============== SelfHeal-Net ATTACK MENU (twin only) ==============="
    echo "  INTERNAL employee 'ali' ($IP_hr):        EXTERNAL attacker ($IP_internet):"
    echo "   1) read finance salaries                 5) port scan the portal"
    echo "   2) hit the internal database             6) SQL injection on the portal"
    echo "   3) touch the decoy (honeypot)            7) hit the internal servers"
    echo "   4) open the portal (now blocked)         8) enter the decoy on 2323"
    echo "  -------------------------------------------------------------------"
    echo "   p) prepare the twin (start decoy + expose 2323)   x) reset the twin   q) quit"
    echo -n "  choose: "; read -r c
    case "$c" in
        [1-8]) step "$c" ;;
        p) prepare ;;
        x) ./scripts/scenario.sh reset ;;
        q|Q) exit 0 ;;
        *) echo "  ?" ;;
    esac
done

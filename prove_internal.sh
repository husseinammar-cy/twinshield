#!/bin/bash
# prove_internal.sh - لقطة شاملة قبل/بعد حول السيناريو الداخلي (الموظف ali)
set -u
cd "$(dirname "$0")"
[ "$(id -u)" -eq 0 ] || { echo "شغّلني بـ sudo."; exit 1; }
FW="twin_fw"
HRIP="10.0.10.11"

snap(){
  echo "   • Firewall drop_log[$HRIP]: $(ip netns exec "$FW" nft list set inet lab_base drop_log 2>/dev/null | tr ',' '\n' | grep -w "$HRIP" | grep -oE '[0-9]+ packets' || echo '0 packets')"
  echo "   • Quarantine set         : [$(ip netns exec "$FW" nft list set inet lab_base quarantine 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | paste -sd' ' -)]"
  echo "   • Honeypot log lines     : $([ -f state/honeypot.log ] && wc -l < state/honeypot.log || echo 0)"
}

echo ">> تنظيف التوأم لحالة نظيفة..."
./scripts/scenario.sh reset >/dev/null 2>&1

echo; echo "================= BEFORE (قبل) ================="
snap

echo; echo "================= ATTACK (الهجوم الداخلي - ali) ================="
./scripts/scenario.sh internal

echo; echo "================= AFTER (بعد) ================="
snap
echo; echo "الفرق بين قبل وبعد = الدليل."

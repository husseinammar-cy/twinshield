#!/bin/bash
# prove_external.sh - لقطة شاملة قبل/بعد حول السيناريو الخارجي (3 طبقات)
set -u
cd "$(dirname "$0")"
[ "$(id -u)" -eq 0 ] || { echo "شغّلني بـ sudo."; exit 1; }
FW="twin_fw"

snap(){
  echo "   • Firewall drop_log  : $(ip netns exec "$FW" nft list set inet lab_base drop_log 2>/dev/null | grep -oE '[0-9.]+ \. [0-9]+' | paste -sd' | ' - || echo 'فارغ')"
  echo "   • Quarantine set     : [$(ip netns exec "$FW" nft list set inet lab_base quarantine 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+' | paste -sd' ' -)]"
  echo "   • Suricata SQLi drops: $([ -f state/$FW/eve.json ] && grep -c '"signature_id":1000002' state/$FW/eve.json || echo 0)"
  echo "   • Honeypot log lines : $([ -f state/honeypot.log ] && wc -l < state/honeypot.log || echo 0)"
}

echo ">> تنظيف التوأم لحالة نظيفة..."
./scripts/scenario.sh reset >/dev/null 2>&1

echo; echo "================= BEFORE (قبل) ================="
snap

echo; echo "================= ATTACK (الهجوم الخارجي) ================="
./scripts/scenario.sh external

echo; echo "================= AFTER (بعد) ================="
snap
echo; echo "الفرق بين قبل وبعد = الدليل."

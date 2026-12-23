# Drill 3 — الحل

**الخلل:** انضافت قاعدة `ct state established,related accept` **بأول** الـ forward chain.

**ليش الـ SQLi رجع يعبر؟** الـ HTTP request ينبعث بعد الـ handshake، يعني هو باكت `established`.
هاي القاعدة تقبله قبل ما يوصل لـ `jump to_ips`، فـ Suricata ما يشوف غير الـ SYN.
ما يشوف الـ URL أبداً، فما يگدر يطابق `union select`.

**الدليل:**
- `base_hash.sh` يطلع hash مختلف عن `state/base.sha256`، يعني أحد غيّر القواعد.
- `nft -a list chain` يطلع القاعدة الغريبة بأول الـ chain مع رقم `handle`.

**الإصلاح (طريقتين):**
1. امسح القاعدة برقمها:
   ```
   sudo ip netns exec fw nft -a list chain inet lab_base forward | grep "established,related accept"
   sudo ip netns exec fw nft delete rule inet lab_base forward handle <N>
   ```
2. أو رجّع الـ baseline الأصلي كامل (atomic) وشغّل الـ IPS:
   ```
   sudo ./scripts/stage2_firewall.sh
   sudo ./scripts/stage3_suricata.sh restart
   ```

**التأكد:**
```
sudo ./scripts/base_hash.sh fw ; cat state/base.sha256     # نفس الرقم
sudo ./tests/stage3_test.sh                                # 0 failed
```

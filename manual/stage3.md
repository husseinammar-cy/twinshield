# Stage 3 — Suricata (IPS inline عبر NFQUEUE)

## الهدف
- Suricata يشتغل **inline** داخل `fw`. كل باكت مسموح (جديد أو established) يروح لـ Suricata،
  و Suricata يقرر: يمرره أو يرميه.
- قواعدنا الخاصة بملف صغير `suricata/local.rules`.
- نشوف قاعدة الـ SQLi كـ `alert` (تسجل بس)، وبعدين كـ `drop` (تمنع).
- الـ quarantine ينرمي **قبل** الـ queue.
- نقرر **fail-closed** ونشرح ليش.
- نعالج مشكلة الـ checksum بالـ veth.

## الملفات
| الملف | شنو |
|---|---|
| `suricata/suricata-lab.yaml` | إعدادات Suricata (صغيرة، كل سطر مشروح) |
| `suricata/local.rules` | 4 قواعد: scan، SQLi (`drop`)، brute force، movement |
| `suricata/local_alert.rules` | نفسها، بس قاعدة الـ SQLi `alert` (للعرض) |
| `nft/ips_on.nft` / `nft/ips_off.nft` | يحوّل `to_ips` لـ queue أو accept |
| `scripts/stage3_suricata.sh` | `start` / `stop` / `restart` / `ips-off` |
| `scripts/base_hash.sh` | بصمة الـ baseline |
| `tests/stage3_test.sh` | 17 فحص |

**قبل ما تبدي:** Stage 2 مبني (`sudo ./tests/stage2_test.sh` → 0 failed).

---

## الخطوة 1 — سيرفر ويب تجريبي بالـ dmz
(بمرحلة 4 يصير هذا البورتال الحقيقي.)
```
sudo ip netns exec dmz python3 -m http.server 8080 --bind 10.0.20.10 --directory tests/tools &
sudo ip netns exec internet curl -s -o /dev/null -w "%{http_code}\n" http://10.0.20.10:8080/
```
**المتوقع:** `200`

---

## الخطوة 2 — مشكلة الـ checksum بالـ veth (شوفها بعينك)
```
sudo ip netns exec internet tcpdump -nn -vv -i nic0 -c 2 tcp port 8080 &
sudo ip netns exec internet curl -s -o /dev/null http://10.0.20.10:8080/
```
**المتوقع (مثال حقيقي):** `cksum 0x5a7b (incorrect -> 0xb020)`

**الشرح:**
- الـ kernel يأجل حساب الـ checksum للـ "كارت"، وهذا اسمه tx offload.
- الـ veth كارت وهمي، ما يحسبه أبداً، فـ tcpdump يشوف checksum ناقص.
- أي أداة تلقط من الكارت (tcpdump، أو Suricata بوضع af-packet) تعتبر الباكت **خربان**.

**قياس حقيقي بالـ sandbox:** بوضع NFQUEUE (وضعنا)، Suricata شاف `tcp.invalid_checksum = 0`
حتى والـ offload شغال، لأن الـ kernel يكمل الـ checksum قبل ما يسلم الباكت للـ queue.

**قرارنا:**
1. نطفي الـ tx offload على كل الـ veth حتى الـ checksum يصير صحيح من المصدر، وأدلة tcpdump تصير نظيفة.
2. نخلي `checksum-validation: yes` بـ Suricata. ما نطفي الفحص حتى نخفي المشكلة.
3. الفحص يتأكد إن `tcp.invalid_checksum = 0`.

```
sudo ip netns exec internet ethtool -K nic0 tx off
sudo ip netns exec internet ethtool -k nic0 | grep tx-checksumming
```
**المتوقع:** `tx-checksumming: off`. وعيد الـ tcpdump: يطلع `(correct)` لباكتات internet.
السكربت يسويها لكل الـ veth (`fw-*` و `nic0` بكل namespace).

---

## الخطوة 3 — اقرا القواعد
```
cat suricata/local.rules
```
شرح قاعدة الـ SQLi:
```
drop http any any -> $DMZ_NET 8080 (msg:"LAB SQLi: union select in URI"; flow:to_server,established; http.uri; content:"union select"; nocase; ... sid:1000002; rev:1;)
```
- `drop` = ارمي الباكت (وباقي الـ flow). `alert` = سجل بس.
- `http` = Suricata يفهم الـ HTTP ويقرا الـ URL حتى لو البورت 8080.
- `flow:to_server,established` = بس الطلبات الرايحة للسيرفر بعد الـ handshake.
  **لهذا لازم الـ established يمر بالـ queue.**
- `http.uri; content:"union select"; nocase` = الـ URL (بعد فك `%20` لمسافة) بيه "union select" بأي حروف كبيرة أو صغيرة.
- `sid` = رقم القاعدة. `rev` = نسختها.

---

## الخطوة 4 — شغّل Suricata بوضع ALERT
```
sudo LOCAL_RULES=$PWD/suricata/local_alert.rules ./scripts/stage3_suricata.sh start
```
السكربت يسوي:
- يطفي الـ offload.
- يجمع القواعد بملف `state/fw/active.rules`.
- يشغل:
  ```
  ip netns exec fw suricata -c suricata/suricata-lab.yaml -q 0 -S state/fw/active.rules -l state/fw -D --pidfile state/fw/suricata.pid
  ```
  - `-q 0` = اقرا من NFQUEUE رقم 0.
  - `-S` = ملف القواعد (بس هذا).
  - `-l` = مكان الـ logs.
  - `-D` = بالخلفية (daemon).
- ينتظر `Engine started`.
- يحمّل `nft/ips_on.nft` بشكل atomic.

**المتوقع:** `Suricata in fw started: 4 rules successfully loaded`

**التأكد:**
```
sudo ip netns exec fw nft list chain inet lab_base to_ips
```
**المتوقع:** `queue to 0` (بدون `bypass`).

---

## الخطوة 5 — هجوم SQLi بوضع alert
```
sudo ip netns exec internet curl -s -o /dev/null -w "%{http_code}\n" "http://10.0.20.10:8080/search?q=x%27%20UNION%20SELECT%201,2--"
sudo jq -c 'select(.event_type=="alert") | {sid:.alert.signature_id, action:.alert.action, src:.src_ip, url:.http.url}' state/fw/eve.json
```
**المتوقع (حقيقي من الـ sandbox):**
```
404
{"sid":1000002,"action":"allowed","src":"203.0.113.66","url":"/search?q=x%27%20UNION%20SELECT%201,2--"}
```
الطلب **وصل** للسيرفر (404 لأن السيرفر التجريبي ما عنده `/search`)، و Suricata **سجّل** بس (`allowed`).

---

## الخطوة 6 — نفس القاعدة بوضع DROP
```
sudo ./scripts/stage3_suricata.sh restart
sudo ip netns exec internet curl -s -m 3 -o /dev/null -w "%{http_code}\n" "http://10.0.20.10:8080/search?q=x%27%20UNION%20SELECT%201,2--"
sudo jq -c 'select(.event_type=="alert") | {sid:.alert.signature_id, action:.alert.action}' state/fw/eve.json | tail -1
```
**المتوقع:**
```
000
{"sid":1000002,"action":"blocked"}
```
`000` = ماكو رد خلال 3 ثواني. الباكت انرمى. وطلب عادي (`http://10.0.20.10:8080/`) يبقى `200`.

---

## الخطوة 7 — الـ quarantine قبل الـ queue
```
sudo ip netns exec fw nft add element inet lab_base quarantine '{ 203.0.113.66 timeout 1m }'
sudo ip netns exec internet curl -s -m 3 -o /dev/null -w "%{http_code}\n" "http://10.0.20.10:8080/search?q=x%27%20UNION%20SELECT%201,2--"
sudo ip netns exec fw nft list chain inet lab_base forward | grep "saddr @quarantine"
```
**المتوقع:** `000` والعداد زاد (`counter packets 4 ...`)، و**ماكو alert جديد** بـ eve.json.
**ليش قبل؟**
- الجهاز المحجور ما نحتاج نفحصه، نرميه وبس. هذا أرخص وأسرع.
- إذا مهاجم يغرق الشبكة، ما يضغط على Suricata.

امسحه: `sudo ip netns exec fw nft delete element inet lab_base quarantine '{ 203.0.113.66 }'`

---

## الخطوة 8 — fail-closed
```
sudo ./scripts/stage3_suricata.sh stop
sudo ip netns exec internet curl -s -m 3 -o /dev/null -w "%{http_code}\n" http://10.0.20.10:8080/
```
**المتوقع:** `000`. Suricata واقف، فماكو ترافيك.
```
sudo ./scripts/stage3_suricata.sh start
```
يرجع `200`.

**ليش fail-closed (بدون `bypass`)؟**
- لو اخترنا fail-open، المهاجم يگدر يوگّف Suricata (يغرقه أو يطيحه)، وبعدها كلشي يعبر بدون فحص.
  يعني الحماية تختفي بالضبط وقت الهجوم.
- fail-closed يعني الخدمة توگف، والموظفين يلاحظون فوراً (الـ staff tests بمرحلة 6 تفشل).
- **الثمن:** توفر أقل. لو نريد عكس هذا نضيف `bypass` لقاعدة الـ queue، بس هذا قرار واعي.

---

## السكربت السريع
```
sudo ./scripts/stage3_suricata.sh start
sudo ./tests/stage3_test.sh          # 17 فحص، وينتهي بوضع drop
```

## أسئلة الدكتور المتوقعة
**1) ليش NFQUEUE مو af-packet؟**
af-packet ينسخ الباكت ويراقب بس (IDS)، فما يگدر يرمي إلا بـ trick. NFQUEUE يخلي الـ kernel ينتظر
حكم Suricata على **كل** باكت، يعني IPS حقيقي. وبنفس الوقت nftables يقرر شنو يروح للـ queue،
فالـ quarantine وقواعد الـ zones تشتغل قبل Suricata.

**2) المهاجم كتب `UNION/**/SELECT`. القاعدة تمسكه؟**
لا. `content:"union select"` يدور على مسافة بالضبط. هاي نقطة ضعف حقيقية (evasion).
بمرحلة 6 المهاجم يجربها، والحلقة تختار قالب قاعدة أقوى بـ `pcre`.

**3) شلون تثبت إن Suricata يشوف الترافيك الـ established؟**
باكت الـ HTTP request نفسه established (بعد الـ handshake). لو Suricata ما يشوفه، قاعدة الـ SQLi
ما تشتغل أبداً. الفحص يثبت إنها اشتغلت (`blocked`). وتمرين الكسر يوريك العكس.

## طلبين تغيير مباشرة
1. "خلّي قاعدة الـ brute force تمنع (drop) بعد 5 محاولات بدل ما تنبه بعد 3."
   عدّل sid 1000003: `alert` → `drop` و `count 3` → `count 5` و `rev:2`، وبعدها `restart`.
2. "ضيف قاعدة alert لأي طلب فيه `../` بالـ URL (path traversal)."
   مثال:
   ```
   alert http any any -> $DMZ_NET 8080 (msg:"LAB path traversal"; flow:to_server,established; http.uri; content:"../"; sid:1000005; rev:1;)
   ```
   **انتبه:** `http.uri` normalized. جرّب `curl --path-as-is "http://10.0.20.10:8080/../../etc/passwd"`
   وشوف إذا يطلع alert. إذا ما طلع، جرّب `http.uri.raw`.

## تمرين كسر وتصليح
```
sudo ./drills/stage3_break.sh
```
تلميحات: `drills/stage3_hints.md`. الحل: `drills/stage3_solution.md`.

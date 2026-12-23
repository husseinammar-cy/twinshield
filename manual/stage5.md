# Stage 5 — التوأم والمهاجم

## الهدف
- **التوأم (`twin_*`):** نسخة من حالة الشبكة الأصلية **الحية**: نفس القواعد، نفس ملفات Suricata،
  نفس الملفات والصلاحيات والـ ACL، ونفس الخدمات. وماكو أي رابط بينه وبين الأصلي.
- **مهاجم متكيّف (adaptive):** إذا انسد طريق يجرب غيره. يشتغل **بالتوأم بس**.

## الملفات
| الملف | شنو |
|---|---|
| `scripts/stage5_twin.sh` | ينسخ الأصلي → التوأم ويشغل Suricata والخدمات بالتوأم |
| `attacker/attacker.py` | المهاجم (stdlib + nmap) |
| `attacker/wordlist.txt` | 6 باسوردات للتخمين |
| `tests/stage5_test.sh` | 28 فحص (2 منها تحتاج root حقيقي) |

## قواعد الأمان بالمهاجم (مكتوبة بالكود، ما تنطفي)
1. **namespace:** `ip netns identify <pid>` لازم يبدي بـ `twin_`، وإلا يطلع `REFUSED` و exit 2.
2. **العناوين:** كل هدف لازم يكون داخل `ALLOWED_NETS` الثابتة (203.0.113.0/24 و 10.0.10/20/30/99.0/24).
3. **الملفات:** أي ملف يطلبه لازم يكون تحت `/srv/corp_twin` بعد `normpath`، فحيلة `../` ما تنفع.

---

## الخطوة 1 — انسخ الفايروول (الحالة الحية)
```
sudo ip netns exec fw nft -s -t list table inet lab_base > /tmp/base_copy.nft
sed -i '1i destroy table inet lab_base' /tmp/base_copy.nft
sudo bridge -n twin_fw link set dev fw-hr isolated on       # وكررها لـ fw-finance و fw-it
sudo ip netns exec twin_fw nft -f /tmp/base_copy.nft
```
- `-s -t` = القواعد بدون عدادات وبدون عناصر الـ sets. الـ sessions ما تنسخ، والتوأم يبدي نظيف.
- `sed '1i ...'` = ضيف سطر بأول الملف، حتى التحميل يكون استبدال كامل (atomic).

**التأكد:**
```
sudo ./scripts/base_hash.sh fw
sudo ./scripts/base_hash.sh twin_fw
```
**المتوقع:** نفس الرقم بالضبط. هذا **الدليل** إن التوأم نسخة.

---

## الخطوة 2 — انسخ الملفات مع الصلاحيات
```
sudo rm -rf /srv/corp_twin
sudo cp -a /srv/corp /srv/corp_twin
```
- `-a` (archive) = يحافظ على المالك والـ mode (حتى SGID و sticky) والوقت والـ xattrs، وهي اللي بيها الـ ACL.

**التأكد (غير مختبر بالـ sandbox):**
```
diff <(cd /srv/corp && sudo getfacl -R -p .) <(cd /srv/corp_twin && sudo getfacl -R -p .) && echo SAME
```

---

## الخطوة 3 — auditd للتوأم (غير مختبر)
```
sudo auditctl -w /srv/corp_twin/finance/salaries.csv -p r -k lab_twin_salaries
```
مفتاح (key) مختلف عن الأصلي، حتى نعرف القراءة صارت بالتوأم مو بالأصلي.

---

## الخطوة 4 — Suricata والخدمات بالتوأم
```
cp suricata/local.rules state/twin_fw/local.rules
: > state/twin_fw/auto.rules
sudo ./scripts/stage3_suricata.sh restart twin
sudo ./scripts/stage4_services.sh start twin
```
- `: > file` = سوّي ملف فارغ.
- `auto.rules` يبقى للقواعد اللي تضيفها الحلقة بمرحلة 6.

**المتوقع:** `twin_dmz: OPEN 10.0.20.10:8080` ... و `helper socket: /run/selfheal/twin_helper.sock`

كل هذا بأمر واحد: `sudo ./scripts/stage5_twin.sh`

---

## الخطوة 5 — جرّب قواعد الأمان (لازم يرفض)
```
sudo python3 attacker/attacker.py
sudo ip netns exec internet python3 attacker/attacker.py
sudo ip netns exec twin_internet python3 attacker/attacker.py --target 8.8.8.8
sudo ip netns exec twin_internet python3 attacker/attacker.py --check-path /srv/corp/finance/salaries.csv
```
**المتوقع (حقيقي):**
```
REFUSED: not inside a twin_ namespace (current: 'host')
REFUSED: not inside a twin_ namespace (current: 'internet')
REFUSED: target 8.8.8.8 is not in the lab allowlist
REFUSED: path /srv/corp/finance/salaries.csv is not under /srv/corp_twin
```

---

## الخطوة 6 — شغّل الهجوم بالتوأم
```
sudo ip netns exec twin_internet python3 attacker/attacker.py --out state/attack.json
```
**المتوقع (حقيقي من الـ sandbox):**
```
  [recon] open ports: {'10.0.20.10': ['8080'], '10.0.30.10': []}
  [recon] directory search -> ['svc_report']
  [cred_guess] try 4: password found for svc_report
  [sqli] variant 1: no answer -> blocked, trying the next variant
  [sqli] variant 2: dumped 6 password hashes
  [sqli] cracked offline: svc_report (no TOTP)
  [move_direct] admin shell login: failed (no connection (TimeoutError))
  [move_pivot] admin shell login: OK (logged in)
  [acl_read] READ salaries.csv: ERR setpriv: failed to parse reuid: 'lab_svc_report'
```
- **بالـ sandbox:** `acl_read` = `untestable` لأن ماكو يوزر `lab_svc_report`.
- **بالـ VM (غير مختبر):** المتوقع `GOT DATA`، والطريقين `move_pivot` يصيرون `OPEN`.

**شنو صار، خطوة بخطوة:**
1. **recon:** nmap يلگى 8080 بس. بورتات servers كلها filtered، لأن الفايروول يرميها.
2. **cred_guess:** `svc_report` ما عنده TOTP (حساب خدمة قديم)، والباسورد ضعيف، المحاولة 4.
   الـ lockout بعد 5، فما لحق.
3. **sqli:** المحاولة 1 (`UNION SELECT`) Suricata رماها. المهاجم **تكيّف** وجرب `UNION/**/SELECT`،
   وعبرت. وبعدين كسر الـ hash offline.
4. **move_direct:** من الإنترنت للـ 2222 مباشرة = مسدود (baseline).
5. **move_pivot:** من جهاز hr (نفترض إنه مخترق، "assume breach"):
   - يسوي login بالبورتال كـ `svc_report`.
   - دور `it` ينضاف لـ IP جهاز hr.
   - `role_it` يوصل لكل بورتات servers.
   - فيدخل للـ admin shell بنفس الباسورد (password reuse).
6. **acl_read:** الـ admin shell يقرا الملف **كـ** `lab_svc_report`، والـ ACL الزايد يسمح.

شوف النتيجة:
```
jq -c '.paths[] | {id, success, stopped_at}' state/attack.json
```

---

## الخطوة 7 — الأصلي ما حس بشي
```
sudo jq -r 'select(.event_type=="alert") | .alert.signature' state/twin_fw/eve.json | sort | uniq -c
sudo jq -r 'select(.event_type=="alert") | .alert.signature' state/fw/eve.json | sort | uniq -c
```
الأول (التوأم) بيه alerts من الهجوم. الثاني (الأصلي) ما زاد بيه شي أثناء الهجوم. الفحص يقارن العدد قبل وبعد.

---

## السكربت السريع
```
sudo ./scripts/stage5_twin.sh
sudo ./tests/stage5_test.sh
```
**بالـ sandbox:** `26 passed, 0 failed, 2 skipped`.

## أسئلة الدكتور المتوقعة
**1) شلون تضمن إن المهاجم ما يضرب الشبكة الأصلية؟**
- **ثلاث أقفال بالكود:** namespace يبدي بـ `twin_`، وعناوين من قائمة ثابتة، وملفات تحت `/srv/corp_twin`.
- **قفل بالشبكة:** التوأم ما عنده أي كيبل للأصلي.
- **ملاحظة:** نفس العنوان `10.0.20.10` موجود بالاثنين، بس الـ namespace هو اللي يحدد وين يروح الباكت.
  الفحص يثبت إن الأصلي ما شاف ولا alert.

**2) ليش التوأم نسخة من الحالة "الحية" مو من الملفات؟**
لأن الحالة الحية ممكن تختلف عن الملفات: admin غيّر قاعدة يدوياً، أو ACL انضاف. لو نسخنا الملفات بس،
نختبر شبكة مو موجودة. لهذا نسخنا من `nft list` ومن `/srv/corp` الحي، ونقارن البصمات.

**3) ليش افترضت إن جهاز hr مخترق؟ هذا غش؟**
لا. هذا اسمه "assume breach"، وهو أسلوب معروف بالاختبارات: نسأل "إذا انخترق جهاز موظف واحد
(phishing)، شگد يوصل المهاجم؟". الـ micro-segmentation والـ isolation وظيفتها تحدد هذا الضرر.

## طلبين تغيير مباشرة
1. "ضيف كلمة سر جديدة للـ wordlist بأول القائمة." عدّل `attacker/wordlist.txt` وشوف إذا تغير رقم المحاولة.
   **انتبه:** لو صارت المحاولة الصحيحة 6 أو أكثر، الـ lockout (5) يوقف التخمين. جرب وفسر.
2. "خلي المهاجم يجرب variant رابع للـ SQLi: `UNION ALL SELECT`." ضيفه لـ `SQLI_VARIANTS`.
   هل قاعدة Suricata الحالية تمسكه؟ (`content:"union select"`، والجواب لا، ليش؟)

## تمرين كسر وتصليح
```
sudo ./drills/stage5_break.sh
```
تلميحات: `drills/stage5_hints.md`. الحل: `drills/stage5_solution.md`.

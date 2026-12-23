# Stage 2 — الفايروول (nftables)

## الهدف
- **baseline ثابت** (default drop) ما تعدله الأتمتة أبداً.
- **طبقة dynamic** فوقه: sets إلها timeout (أدوار الموظفين، admin مؤقت، quarantine).
- **micro-segmentation** بين الـ zones.
- **bridge port isolation**: hr و finance و it ما يحچون ويه بعض مباشرة.
- لما نسحب الصلاحية، نمسح اتصالات الـ conntrack المطابقة.

كل شي داخل namespace `fw`. فايروول الـ host **ما ينلمس**، وما نستخدم `flush ruleset` أبداً.

## الملفات
| الملف | شنو |
|---|---|
| `nft/lab_base.nft` | الـ baseline الثابت: sets + قواعد |
| `nft/lab_auto_empty.nft` | جدول الأتمتة (فارغ). بمرحلة 6 ينضاف إله `drop` بس |
| `scripts/stage2_firewall.sh` | البناء السريع |
| `tests/stage2_test.sh` | 30 فحص |
| `tests/tools/probe.py` | يجرّب اتصال TCP: يطبع `OPEN` أو `BLOCKED` |
| `tests/tools/echo_server.py` / `echo_client.py` | سيرفر وكلاينت صغار للتجربة |

**قبل ما تبدي:** Stage 1 لازم يكون مبني (`sudo ./tests/stage1_test.sh` → 0 failed).
كل الأوامر من داخل `~/selfheal-net`.

---

## الخطوة 1 — "قبل": المهاجم يوصل للـ servers
نشغل سيرفر تجربة على servers بورت 2222:
```
sudo ip netns exec servers python3 tests/tools/echo_server.py 10.0.30.10 2222 &
```
- `&` = يشتغل بالخلفية.

من المهاجم (internet):
```
sudo ip netns exec internet python3 tests/tools/probe.py 10.0.30.10 2222
```
**المتوقع:** `OPEN    10.0.30.10:2222`
**الشرح:** بدون فايروول، `fw` راوتر بس. أي أحد يوصل لأي مكان. هذا الدليل "قبل".

---

## الخطوة 2 — bridge port isolation
```
sudo bridge -n fw link set dev fw-hr isolated on
sudo bridge -n fw link set dev fw-finance isolated on
sudo bridge -n fw link set dev fw-it isolated on
```
- `bridge -n fw` = أمر `bridge` داخل namespace fw.
- `isolated on` = هذا الـ port ما يگدر يبعث لـ port ثاني معزول. يگدر يحچي بس ويه الـ bridge نفسه (الـ gateway).

**التأكد:**
```
sudo bridge -n fw -d link show dev fw-hr | grep -o "isolated [a-z]*"
sudo ip netns exec hr ping -c1 -W1 10.0.10.12      # finance
sudo ip netns exec hr ping -c1 -W1 10.0.10.1       # gateway
```
**المتوقع:** `isolated on`، ping لـ finance `0 received`، ping للـ gateway `1 received`.
**ليش؟** هذا يسد الثغرة اللي حچينا عليها بـ Stage 1: الترافيك داخل نفس الـ zone ما چان يمر بالفايروول.
هسه إذا انخترق جهاز hr، ما يگدر يهاجم finance مباشرة.

---

## الخطوة 3 — اقرا الـ baseline قبل ما تحمّله
```
less nft/lab_base.nft
```
النقاط اللي لازم تشرحها:
1. `destroy table inet lab_base` = امسح **جدولنا بس** إذا موجود. ما نستخدم `flush ruleset` لأنه يمسح كلشي.
2. `set role_hr { type ipv4_addr; flags timeout; }` = قائمة عناوين، كل عنوان إله وقت انتهاء.
3. `policy drop` = أي شي ما سمحنا بيه ينرفض (default drop).
4. ترتيب الـ forward chain مهم:
   - quarantine أول شي (يندرب قبل ما يوصل للـ IPS)
   - invalid و spoofing
   - `ct state established,related jump to_ips`، يعني الترافيك القائم **هم** يروح للـ IPS، مو accept مباشر
   - بعدها قواعد الاتصالات الجديدة (micro-segmentation)
5. `chain to_ips` هسه بيه `accept` بس. بـ Stage 3 يصير `queue` لـ Suricata.

---

## الخطوة 4 — حمّل الـ baseline (ذري / atomic)
```
sudo ip netns exec fw nft -f nft/lab_base.nft
sudo ip netns exec fw nft -f nft/lab_auto_empty.nft
```
- `nft -f FILE` = يحمّل الملف كله **بعملية وحدة (atomic)**. يا ينجح كله يا ما يتغير شي.
  ماكو لحظة يكون بيها الفايروول نص محمّل.

**التأكد:**
```
sudo ip netns exec fw nft list tables
```
**المتوقع:**
```
table inet lab_base
table inet lab_auto
```

---

## الخطوة 5 — "بعد": المهاجم ما يوصل
```
sudo ip netns exec internet python3 tests/tools/probe.py 10.0.30.10 2222
```
**المتوقع:** `BLOCKED 10.0.30.10:2222 (TimeoutError)`
**ليش Timeout مو Refused؟** لأن `drop` يرمي الباكت بصمت. المهاجم ما يعرف إذا البورت موجود أو لا.
(`reject` چان يرد برسالة، وهذا يعطي المهاجم معلومة.)

---

## الخطوة 6 — احفظ بصمة الـ baseline (hash)
```
sudo ip netns exec fw nft -s -t list table inet lab_base | sha256sum
```
- `-s` (stateless) = بدون أرقام العدادات، لأنها تتغير مع كل باكت.
- `-t` (terse) = بدون عناصر الـ sets، لأنها تتغير مع كل login.
- النتيجة: البصمة تتغير **بس** إذا تغيرت القواعد نفسها.

السكربت يحفظها بـ `state/base.sha256`. بمرحلة 6 الأتمتة تتأكد منها قبل وبعد كل تغيير.

> **ملاحظة صادقة:** root يگدر يعدل أي جدول. ماكو شي تقني "يمنع" root.
> الحماية إن الأتمتة تكتب بس بجدول `lab_auto` (قواعد `drop` من قوالب ثابتة)،
> وأي تغيير بالـ baseline ينكشف بالـ hash.

---

## الخطوة 7 — الطبقة الـ dynamic: login مع timeout
خلّي hr يدخل كأنه سوّى login (بمرحلة 4 البورتال يسويها):
```
sudo ip netns exec servers python3 tests/tools/echo_server.py 10.0.30.10 8000 &
sudo ip netns exec hr python3 tests/tools/probe.py 10.0.30.10 8000          # BLOCKED
sudo ip netns exec fw nft add element inet lab_base role_hr '{ 10.0.10.11 timeout 30s }'
sudo ip netns exec hr python3 tests/tools/probe.py 10.0.30.10 8000          # OPEN
sudo ip netns exec fw nft list set inet lab_base role_hr
```
**المتوقع:**
```
elements = { 10.0.10.11 timeout 30s expires 29s940ms }
```
- `timeout 30s` = بعد 30 ثانية العنوان ينشال **وحده**، حتى لو البورتال وگف.
- انتظر 30 ثانية وعيد `probe.py`. تطلع `BLOCKED`.
- جرّب هم: `probe.py 10.0.30.10 5432` من hr تطلع `BLOCKED`، لأن دور hr يسمح بـ 8000 بس.

---

## الخطوة 8 — سحب الصلاحية + conntrack
افتح اتصال وخليه مفتوح:
```
sudo ip netns exec fw nft add element inet lab_base role_hr '{ 10.0.10.11 timeout 10m }'
sudo ip netns exec hr nc 10.0.30.10 8000
```
اكتب `hello` وEnter. يرجعلك `hello`. **خلي الـ nc مفتوح.** بترمينال ثاني:
```
sudo ip netns exec fw nft delete element inet lab_base role_hr '{ 10.0.10.11 }'
```
ارجع للـ nc واكتب `again`: **يرجع!** ليش؟ لأن الاتصال `established`، والـ set يتفحص بس للاتصالات الجديدة.

شوف الاتصال بجدول conntrack:
```
sudo ip netns exec fw conntrack -L -p tcp --dport 8000
```
**المتوقع:**
```
tcp  6 431999 ESTABLISHED src=10.0.10.11 dst=10.0.30.10 sport=41270 dport=8000 ... [ASSURED]
```
امسحه:
```
sudo ip netns exec fw conntrack -D -s 10.0.10.11
```
اكتب بالـ nc `third`: **ما يرجع شي.** الاتصال انقطع.
**ليش؟** بعد المسح، الباكت الجاي يعتبر `new`، والعنوان مو بالـ set، فينطبق `policy drop`.
لهذا البورتال (عبر الـ helper بمرحلة 4) يسوي الخطوتين دائماً: يشيل العنوان من الـ set ويمسح الـ conntrack.

نظّف:
```
sudo pkill -f "tests/tools/echo_server.py"
```

---

## السكربت السريع
```
sudo ./scripts/stage2_firewall.sh       # isolation + baseline + auto table + hash
sudo ./tests/stage2_test.sh             # 30 فحص
```

## أسئلة الدكتور المتوقعة
**1) ليش ما حطيت `ct state established accept` بأول الـ chain مثل كل الأمثلة؟**
لأن بـ Stage 3 الـ IPS يشتغل على `to_ips`. لو قبلنا الـ established مباشرة، Suricata يشوف بس أول
باكت (SYN)، وما يشوف الـ HTTP request نفسه اللي بيه الـ SQL injection. فكل الترافيك المسموح، جديد أو قائم،
يمر من `to_ips`.

**2) الأتمتة تكدر تفتح ثغرة؟**
الأتمتة تكتب بس بجدول `lab_auto`. والـ packet لازم ينقبل من **كل** الجداول على نفس الـ hook.
`drop` بأي جدول نهائي، و`accept` بجدول واحد ما يكفي. فـ `lab_auto` يگدر **يشدد بس**، ما يگدر يفتح.
وبمرحلة 6 الـ validator يرفض أي قاعدة مو `drop` ومو من القوالب.

**3) شنو الفرق بين timeout بالـ set وبين logout؟**
الـ logout يشيل العنوان فوراً (ويمسح conntrack). الـ timeout شبكة أمان: إذا البورتال طاح، أو المستخدم
سد اللابتوب بدون logout، الصلاحية تنتهي وحدها. ماكو session أبدية.

## طلبين تغيير مباشرة
1. "خلّي finance يوصل لـ servers:8000 بس، مو 5432." غيّر سطر `@role_finance` بـ `nft/lab_base.nft`،
   حمّله بـ `nft -f`، احفظ الـ hash الجديد (`scripts/stage2_firewall.sh` يسويها)، وجرّب بـ `probe.py`.
2. "ضيف عنوان 203.0.113.66 للـ quarantine لمدة دقيقتين." الأمر:
   `sudo ip netns exec fw nft add element inet lab_base quarantine '{ 203.0.113.66 timeout 2m }'`
   ثم `probe.py 10.0.20.10 8080` من internet → BLOCKED. شوف العداد:
   `sudo ip netns exec fw nft list chain inet lab_base forward | grep quarantine`

## تمرين كسر وتصليح
```
sudo ./drills/stage2_break.sh
```
تلميحات: `drills/stage2_hints.md`. الحل: `drills/stage2_solution.md`.

# Stage 6 — حلقة الإصلاح الذاتي والقياسات

## الهدف
1. نهاجم التوأم، ونسجل كل طريق نجح، وكل خطوة انكشفت.
2. نختار إصلاحات من **قوالب ثابتة بس**: قاعدة nft، قاعدة Suricata، شيل ACL.
   نختار أرخص مجموعة تقطع أكثر طرق، ونطبع السبب.
3. **نحفظ الحالة**، نطبق بالتوأم، نعيد الهجوم، ونشغل staff tests.
4. إذا الهجوم انسد **و** كل الـ staff tests نجحت: نعرض التغيير و**نسأل** قبل الأصلي.
   غير هيچ: rollback.
5. قياسات حقيقية بـ CSV لأربع مستويات حماية.

## الملفات
| الملف | شنو |
|---|---|
| `selfheal/common.py` | أسماء الشبكتين + أداة `run` |
| `selfheal/fixes.py` | **5 قوالب ثابتة** + validator + save/apply/rollback |
| `selfheal/choose.py` | الاختيار (cost / cut / earliest) + self test |
| `selfheal/staff_tests.py` | 6 أفعال موظفين عادية |
| `selfheal/detect.py` | شنو انكشف (Suricata، drop_log، auditd) |
| `selfheal/loop.py` | الحلقة |
| `selfheal/measure.py` | القياسات → `results/measurements.csv` |
| `tests/stage6_test.sh` | 21 فحص |

## القوالب (ما يوجد غيرها)
| id | النوع | الكلفة | يقطع | شنو |
|---|---|---|---|---|
| `NFT_BLOCK_INTERNET_PORTAL` | nft | 1 | recon, cred_guess, sqli | internet ما يوصل للبورتال |
| `NFT_BLOCK_USERS_ADMIN` | nft | 1 | move_pivot | users zone ما يوصل لـ 2222 |
| `SUR_SQLI_STRONG` | suricata | 2 | sqli | `pcre:"/union[\s\S]{0,40}select/i"` |
| `SUR_BRUTE_DROP` | suricata | 2 | cred_guess | drop بعد 3 POST /login بـ 60 ثانية |
| `ACL_REMOVE_SVC_SALARIES` | acl | 1 | acl_read | `setfacl -x u:lab_svc_report salaries.csv` |

**ليش Suricata كلفتها 2؟** كل باكت ينفحص بيها (CPU)، وقواعد المحتوى إلها خطر false positive أكبر من قاعدة بورت.

## الأمان بالحلقة
- قواعد nft تنكتب **بس** بجدول `lab_auto`، كملف كامل يتحمل بـ `nft -f` (atomic).
- **validator:** كل سطر لازم يطابق قالب حرفياً وينتهي بـ `drop`. أي `accept` أو تعديل → رفض.
- **hash الـ baseline** يتفحص قبل وبعد كل apply و rollback. إذا تغير → يوگف.
- **قبل كل تغيير:** `save_state` يحفظ `lab_auto` و `auto.rules` و `applied.json` و `getfacl` بـ `state/backups/`.
- **preflight:**
  - التوأم = الأصلي (hash + نفس الإصلاحات).
  - staff tests تنجح **قبل** أي إصلاح.
- **الأصلي ما يتغير إلا إذا كتبت `yes` وقت التشغيل.** وبعد التطبيق تنشغل staff tests على الأصلي،
  وإذا فشلت يرجع تلقائياً للحالة المحفوظة.

---

## الخطوة 1 — جرّب القطع بالإيد (يدوياً)
```
python3 selfheal/choose.py
```
**المتوقع (حقيقي):** 3 جولات و `choose.py self test OK`. هاي المنطق الصافي، بدون شبكة.

**الترتيب:**
1. أكثر طرق مقطوعة.
2. أقل كلفة.
3. أبكر قطع (`earliest` = مجموع رقم أول خطوة مقطوعة بكل طريق، والأصغر أحسن).
4. الاسم.

---

## الخطوة 2 — staff tests وحدها
```
sudo python3 selfheal/staff_tests.py twin
```
**المتوقع:** 5 PASS، و `report job` = PASS بالـ VM أو SKIP بالـ sandbox.
كل test يفحص **الفعل نفسه** (قرا الملف؟ رجع الـ SUMMARY؟)، مو رسالة البورتال.

---

## الخطوة 3 — طبّق قالب بالإيد وارجعه (save / rollback)
```
cd selfheal
sudo python3 -c 'import fixes; from common import NETS; t=NETS["twin"]; b=fixes.save_state(t,"manual"); print(b); fixes.apply_fixes(t,["NFT_BLOCK_USERS_ADMIN"])'
sudo ip netns exec twin_fw nft list table inet lab_auto
sudo python3 -c 'import fixes; from common import NETS; fixes.rollback(NETS["twin"], "<المسار اللي انطبع>")'
sudo ip netns exec twin_fw nft list table inet lab_auto
cd ..
```
**المتوقع:** بعد الـ apply تشوف `iifname "br-users" ip daddr 10.0.30.10 tcp dport 2222 drop comment "NFT_BLOCK_USERS_ADMIN"`،
وبعد الـ rollback الـ chain فارغ.

---

## الخطوة 4 — الحلقة كاملة
```
sudo python3 selfheal/loop.py
```
**الناتج الحقيقي من الـ sandbox (مختصر):**
```
== ROUND 0: attack the twin as it is ==
    open paths: 1 of 5
      OPEN    sqli_dump
    detected steps: 4 of 5 tried -> cred_guess, move_pivot, recon, sqli   (auditd not available here)
== ROUND 1: choose a fix ==
  CHOSEN: NFT_BLOCK_INTERNET_PORTAL -> cuts 1 of 1 open paths at cost 1 ...
    staff tests:
    FAIL  remote1: portal login from internet    no answer
    RESULT: 1 staff test(s) failed -> ROLL BACK
== ROUND 2: choose a fix ==
    rejected: NFT_BLOCK_INTERNET_PORTAL (breaks staff: remote1: portal login from internet)
  CHOSEN: SUR_SQLI_STRONG -> cuts 1 of 1 open paths at cost 2 ...
    RESULT: attack blocked AND all staff tests pass -> keep SUR_SQLI_STRONG
== VERIFIED IN TWIN in 81 s: SUR_SQLI_STRONG ==
Apply this change to the ORIGINAL network? Type 'yes' to apply:
```

**المتوقع بالـ VM (غير مختبر):** بالـ VM الـ ACL يشتغل، فالطرق المفتوحة بجولة 0 تصير 3
(اثنين `move_pivot>acl_read` + `sqli_dump`). الـ self test بـ `choose.py` يحسب هاي الجولات:
- **جولة 1:** `NFT_BLOCK_INTERNET_PORTAL` → يكسر remote1 → rollback.
- **جولة 2:** `NFT_BLOCK_USERS_ADMIN + SUR_SQLI_STRONG` → يكسر it1 (admin shell).
  الحلقة تجرب كل واحد وحده، تلگى `NFT_BLOCK_USERS_ADMIN` هو السبب، وترفضه.
- **جولة 3:** `SUR_SQLI_STRONG + ACL_REMOVE_SVC_SALARIES` → المتوقع ينجح.

هذا **توقع منطقي**. الأرقام الحقيقية تطلع بتشغيلك.

---

## الخطوة 5 — القياسات
```
sudo python3 selfheal/measure.py
column -s, -t < results/measurements.csv
```
**الأعمدة:**
- `paths_open` = طرق وصلت لهدفها.
- `steps_detected` = خطوات تركت دليل.
- `response_time_s` = من أول هجوم لحد ما إصلاح **تأكد** بالتوأم (فارغ = ماكو رد تلقائي).
- `staff_tests_failed` = عدد أفعال الموظفين اللي فشلت.

**الناتج الحقيقي من الـ sandbox** (الإعادة الثانية بعد تصليح الـ staff test):
```
config          paths_open  detected  response_s  staff_failed
none                   1/5       0/6           -             0
firewall_only          1/5       1/5           -             0
firewall_ips           1/5       4/5           -             0
full_loop              0/5       4/5        74.5             0
```
**ملاحظات صادقة على هاي الأرقام:**
- **`paths_open` = 1** حتى بـ none: بالـ sandbox خطوة `acl_read` ما تنختبر (ماكو يوزرات حقيقية)،
  فالطرق الـ pivot ما تكمل. بالـ VM المتوقع أكثر (غير مختبر).
- **بالتشغيل الأول** `none` طلع بيه 3 staff failed. هذا چان **خطأ بالقياس نفسه**: الـ test چان يشترط
  `network=granted`، وبدون فايروول ماكو set ينضاف. صلحته: الـ test يفحص الفعل نفسه (قرا الملف؟)، وعدت القياس.
- **`none` بيه 6 خطوات tried:** لأن بدون فايروول المهاجم يوصل لـ 2222 مباشرة.
  بس الطريق `move_direct` يوگف بـ `acl_read` (untestable بالـ sandbox).
- **`firewall_only` يكشف `recon` بس:** عبر `drop_log`. ماكو IDS.
- **`firewall_ips`:** الهجوم ينكشف (4 من 5) **بس ما ينسد** (SQLi تعبر بحيلة التعليق).
- **`full_loop`:** صفر طرق، والوقت 74.5 ثانية (75–91 بالتشغيلات المختلفة). أغلبه إعادة تشغيل Suricata
  وهجمات الإعادة والـ staff tests.

---

## السكربت السريع
```
sudo ./scripts/stage6_loop.sh            # توأم جديد + الحلقة (تسأل قبل الأصلي)
sudo ./scripts/stage6_loop.sh twin-only  # بدون ما يلمس الأصلي
sudo ./scripts/stage6_loop.sh measure    # القياسات
sudo ./tests/stage6_test.sh          # 21 فحص (~3.5 دقيقة): يطبق على الأصلي بـ yes ثم يرجعه
sudo python3 selfheal/measure.py     # ~3 دقايق بالـ sandbox
```

## أسئلة الدكتور المتوقعة
**1) ليش قوالب ثابتة؟ ليش ما خليت الأتمتة تكتب أي قاعدة؟**
- القوالب **مراجعة مسبقاً** من بشر، وكلها `drop` (تشدد بس).
- لو الأتمتة تولد قواعد حرة، مهاجم يگدر يأثر بالمدخلات حتى تولد قاعدة تفتح ثغرة.
  والـ validator يرفض أي شي مو حرفياً من القائمة.
- **الثمن:** الحلقة ما تگدر تصلح مشكلة ماكو إلها قالب. تگول "no safe fix found" وتسلّم للبشر.

**2) شلون عرفت أي إصلاح كسر الموظفين، إذا طبقت إصلاحين سوا؟**
ترجع للحالة المحفوظة (rollback)، وتطبق كل واحد **وحده** وتشغل الـ staff tests. اللي يكسر ينرفض،
والثاني يبقى مرشح للجولات الجاية.

**3) ليش ما طبقت الإصلاح مباشرة بالأصلي، ما دام نجح بالتوأم؟**
- التوأم دليل قوي، بس مو ضمان. ممكن يكون فرق ما ننتبه إله.
- فالقاعدة: البشر يوافق (`yes`)، والحالة تنحفظ قبل، والـ staff tests تنعاد **على الأصلي**.
- وإذا فشلت يرجع تلقائياً.

## طلبين تغيير مباشرة
1. "خلي كلفة قواعد Suricata 1 بدل 2." غيّر `cost` بـ `selfheal/fixes.py` وشغّل `python3 selfheal/choose.py`.
   الـ self test راح يفشل لأن الترتيب تغير. فسّر ليش، وشنو الحلقة راح تختار هسه.
2. "ضيف قالب سادس: quarantine للمهاجم 203.0.113.66." **انتبه:**
   - هذا عنصر بـ set مو قاعدة، والمهاجم يگدر يغير IP.
   - ناقش ليش ما خليته قالب. اقتراح: خليه **رد مؤقت** بالحلقة بدل ما يكون إصلاح دائم.

## تمرين كسر وتصليح
```
sudo ./drills/stage6_break.sh
```
تلميحات: `drills/stage6_hints.md`. الحل: `drills/stage6_solution.md`.

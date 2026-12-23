# عرض 10 دقائق — SelfHeal-Net

قبل العرض بدقيقة: `sudo ./scripts/stage7_demo.sh build` ثم `sudo ./scripts/stage7_demo.sh status`
(لازم يطلع **READY for the demo**). خلي ترمنلين مفتوحين.

الوقت تقديري. كل أمر تكتبه بالإيد وتفسره بجملة.

---

## 0:00 — القصة (نص دقيقة، بلا أوامر)
"شبكة شركة صغيرة داخل VM وحدة بلا Docker. عندي نسخة توأم منعزلة، أهاجمها، والنظام
يتعلم من الهجوم ويختار أرخص إصلاح، ويسألني قبل ما يطبّقه على الأصلي."

## 0:30 — الـ host ما تغيّر (دقيقة)
```
ip -br link
sudo ip netns list | head
```
"كل أجهزة المختبر namespaces. الأسماء `fw-*` و `nic0` داخلها بس. `eth0`/`eth1` ما لمستهم."

## 1:30 — الفايروول: default-drop + micro-segmentation (دقيقة ونص)
```
sudo ip netns exec fw nft list chain inet lab_base forward
sudo ./scripts/base_hash.sh fw ; cat state/base.sha256
```
"السياسة `drop`. جدول `lab_base` ثابت، و`lab_auto` بس للأتمتة. البصمة تطابق المعتمدة —
فأعرف إن الأساس ما تغيّر."

## 3:00 — Suricata inline: alert ثم drop (دقيقة ونص)
```
# طلب SQLi بسيط من الإنترنت للبورتال:
sudo ip netns exec internet curl -s "http://10.0.20.10:8080/search?q=x' UNION SELECT 1,2--"
sudo jq -c 'select(.event_type=="alert") | {sid:.alert.signature_id, act:.alert.action}' state/fw/eve.json | tail -2
```
"القاعدة شافت `UNION SELECT` ورمتها (`blocked`). الترافيك المفتوح يمر عبر NFQUEUE،
وإذا Suricata وگفت الترافيك ينقطع (fail-closed)."

## 4:30 — البورتال: login يفتح الوصول بمهلة (دقيقة ونص)
```
sudo ip netns exec hr curl -s -c /tmp/j --data-urlencode "user=hr1" \
  --data-urlencode "password=Hr-Lab-7319!" --data-urlencode "otp=$(python3 app/labauth.py totp JBSWY3DPEHPK3PXP)" \
  http://10.0.20.10:8080/login
sudo ip netns exec fw nft list set inet lab_base role_hr
```
"بعد الـ login، الـ helper (root، هو بس يگدر يعدّل الـ set) ضاف عنوان الموظف لـ `role_hr`
بمهلة 15 دقيقة. الـ logout يشيله ويمسح الـ conntrack."

## 6:00 — المهاجم بالتوأم (دقيقة)
```
sudo ip netns exec twin_internet python3 attacker/attacker.py --out state/attack.json 2>&1 | tail -6
jq -c '.paths[] | {id, success, stopped_at}' state/attack.json
```
"المهاجم يشتغل بالتوأم بس (يرفض غيره). scan → تخمين → SQLi بحيلة التعليق تعبر →
pivot من جهاز hr للـ servers. ثبّت إنه ما يگدر يضرب الأصلي."

## 7:00 — الحلقة: تعلّم، اختار، اسأل (دقيقتين ونص)
```
sudo python3 selfheal/loop.py
```
علّق وانت تمشي:
- **ROUND 0:** طرق مفتوحة + شنو انكشف.
- **الاختيار:** أرخص مجموعة تقطع أكثر طرق، ويطبع السبب.
- **rollback ذكي:** إذا إصلاح كسر الموظفين، يرجع ويرفضه ويجرب غيره.
- **VERIFIED IN TWIN**، وبعدين يسأل. **اكتب `yes` قدام الدكتور** عشان تطبّق على الأصلي،
  والـ staff tests تنعاد على الأصلي.

## 9:30 — القياس (نص دقيقة)
```
column -s, -t < results/measurements.csv
```
"بالأرقام: بلا حماية الهجوم يمر وما ينكشف؛ فايروول+IPS يكشف بس ما يسد كل شي؛
الحلقة الكاملة تسد الطرق المفتوحة، وتوقيت الاستجابة مسجّل."

## لو خلص الوقت بسرعة — سؤال احتياطي
"ليش قوالب ثابتة مو أي قاعدة؟" الجواب بـ `manual/stage6.md` (مراجعة بشرية، كلها drop،
وvalidator يرفض الباقي).

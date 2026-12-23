# Stage 1 — الشبكة (Network Namespaces)

## الهدف
نبني شبكة شركة صغيرة داخل الـ VM بدون Docker: كل جهاز = network namespace،
وكل الأجهزة تمر من namespace واحد اسمه `fw` (هو الراوتر وبعدين يصير الفايروول).
وبعدين نبني نسخة توأم (`twin_`) بنفس العناوين بالضبط، بس ما مربوطة بالأصلية أبداً.

```
                       (no link to eth0 / eth1 / host)
   internet 203.0.113.66
        | nic0
        | fw-internet 203.0.113.1
   +----+------------------------------------------------+
   |                        fw                           |
   |  br-users 10.0.10.1   fw-dmz 10.0.20.1              |
   |   |    |    |         fw-servers 10.0.30.1          |
   |  fw-hr fw-finance fw-it   fw-mgmt 10.0.99.1         |
   +---+----+----+-----------+-----------+-----------+---+
       |    |    |           |           |           |
      hr finance it         dmz       servers       mgmt
    .10.11 .10.12 .10.13  10.0.20.10  10.0.30.10  10.0.99.10

   twin_fw, twin_internet, twin_hr ... = نفس الرسمة بالضبط، جزيرة منفصلة
```

**ملاحظة مهمة:** كل الأوامر تحتاج root. استخدم `sudo` قبل كل أمر.
الأسماء `nic0` و `fw-*` و `br-users` موجودة **بس داخل** الـ namespaces، فما تتعارض ويه `eth0`/`eth1` مال الـ VM.

---

## الخطوة 0 — شوف الوضع قبل ما تبدي
```
ip -br link
sudo ip netns list
```
**المتوقع:** تشوف بس `lo` و `eth0` و `eth1`، و `ip netns list` ما يطلع شي.
**ليش:** حتى تثبت للدكتور إن الـ host ما تغيّر بعد ما نبني.

---

## الخطوة 1 — إنشاء الـ namespaces
```
sudo ip netns add fw
sudo ip netns add internet
sudo ip netns add hr
sudo ip netns add finance
sudo ip netns add it
sudo ip netns add dmz
sudo ip netns add servers
sudo ip netns add mgmt
```
- `ip netns add NAME` = سوّي network stack جديد ومعزول: إله interfaces وراوتات وفايروول وconntrack خاصة بيه.
- ينحفظ كملف بـ `/run/netns/NAME`. ولأن `/run` بالذاكرة، **ينمسح بعد الـ reboot** (لهذا عدنا سكربت).

**التأكد:** `sudo ip netns list` → تطلع 8 أسماء.

---

## الخطوة 2 — شغّل loopback وطفّي IPv6 بكل namespace
مثال لـ `fw` (وكرره لكل الباقي):
```
sudo ip -n fw link set lo up
sudo ip netns exec fw sysctl -w net.ipv6.conf.all.disable_ipv6=1
sudo ip netns exec fw sysctl -w net.ipv6.conf.default.disable_ipv6=1
```
- `ip -n fw` = نفّذ أمر `ip` داخل namespace `fw` (اختصار لـ `ip netns exec fw ip ...`).
- `lo up` = بدون loopback، برامج مثل Suricata والبورتال ما تشتغل صح على 127.0.0.1.
- طفّينا IPv6 لأن كل المختبر IPv4. هيچ ما يصير طريق جانبي بـ IPv6 ما ننتبهله بالفايروول.

**المتوقع:** `net.ipv6.conf.all.disable_ipv6 = 1`

---

## الخطوة 3 — الكيبلات (veth pairs) من fw لكل zone
```
sudo ip -n fw link add fw-internet type veth peer name nic0 netns internet
sudo ip -n fw link add fw-dmz      type veth peer name nic0 netns dmz
sudo ip -n fw link add fw-servers  type veth peer name nic0 netns servers
sudo ip -n fw link add fw-mgmt     type veth peer name nic0 netns mgmt
```
- `veth` = كيبل افتراضي إله طرفين. اللي يدخل من طرف يطلع من الثاني.
- `ip -n fw link add fw-dmz` = الطرف الأول اسمه `fw-dmz` ويُخلق داخل `fw`.
- `peer name nic0 netns dmz` = الطرف الثاني اسمه `nic0` ويُخلق مباشرة داخل `dmz`.
- **ليش هيچ؟** لأن الكيبل ما يظهر أبداً بالـ host. هذا يضمن إنا ما نلمس `eth0`/`eth1`.

**التأكد:** `sudo ip -n fw -br link` → تشوف `fw-internet@if2` ... (`@if2` = رقم الطرف الثاني بالـ namespace الثاني).

---

## الخطوة 4 — الـ users zone: سويچ (bridge) داخل fw
```
sudo ip -n fw link add br-users type bridge
sudo ip -n fw link add fw-hr      type veth peer name nic0 netns hr
sudo ip -n fw link add fw-finance type veth peer name nic0 netns finance
sudo ip -n fw link add fw-it      type veth peer name nic0 netns it
sudo ip -n fw link set fw-hr      master br-users
sudo ip -n fw link set fw-finance master br-users
sudo ip -n fw link set fw-it      master br-users
```
- `type bridge` = سويچ layer 2. ثلاث أجهزة بنفس الشبكة 10.0.10.0/24 تحتاج سويچ.
- `master br-users` = اشبك هذا الكيبل بالسويچ.
- **انتبه:** الترافيك بين hr و finance يمر بالسويچ (layer 2) وما يمر بالراوتنگ. يعني
  فايروول Stage 2 (chain forward) يتحكم **بين الـ zones**، مو داخل نفس الـ zone. نفس الشركات الحقيقية.

**التأكد:** `sudo ip -n fw link show master br-users` → يطلع fw-hr, fw-finance, fw-it.

---

## الخطوة 5 — عناوين الـ gateway على fw وشغّل الـ interfaces
```
sudo ip -n fw addr add 203.0.113.1/24 dev fw-internet
sudo ip -n fw addr add 10.0.10.1/24   dev br-users
sudo ip -n fw addr add 10.0.20.1/24   dev fw-dmz
sudo ip -n fw addr add 10.0.30.1/24   dev fw-servers
sudo ip -n fw addr add 10.0.99.1/24   dev fw-mgmt
sudo ip -n fw link set fw-internet up
sudo ip -n fw link set fw-dmz up
sudo ip -n fw link set fw-servers up
sudo ip -n fw link set fw-mgmt up
sudo ip -n fw link set fw-hr up
sudo ip -n fw link set fw-finance up
sudo ip -n fw link set fw-it up
sudo ip -n fw link set br-users up
```
- العنوان `.1` بكل شبكة = البوابة (gateway) لهاي الـ zone.
- الـ IP ينحط على `br-users` مو على `fw-hr`، لأن البوابة هي السويچ نفسه.

---

## الخطوة 6 — عناوين الأجهزة والـ default route
```
sudo ip -n internet addr add 203.0.113.66/24 dev nic0
sudo ip -n hr       addr add 10.0.10.11/24   dev nic0
sudo ip -n finance  addr add 10.0.10.12/24   dev nic0
sudo ip -n it       addr add 10.0.10.13/24   dev nic0
sudo ip -n dmz      addr add 10.0.20.10/24   dev nic0
sudo ip -n servers  addr add 10.0.30.10/24   dev nic0
sudo ip -n mgmt     addr add 10.0.99.10/24   dev nic0
```
شغّل `nic0` بكل واحد، مثال: `sudo ip -n dmz link set nic0 up` (كرر للـ 7).
```
sudo ip -n internet route add default via 203.0.113.1
sudo ip -n hr       route add default via 10.0.10.1
sudo ip -n finance  route add default via 10.0.10.1
sudo ip -n it       route add default via 10.0.10.1
sudo ip -n dmz      route add default via 10.0.20.1
sudo ip -n servers  route add default via 10.0.30.1
sudo ip -n mgmt     route add default via 10.0.99.1
```
- `default via X` = أي عنوان ما أعرفه، ابعثه لـ fw.

**التأكد:**
```
sudo ip -n dmz route
```
**المتوقع:**
```
default via 10.0.20.1 dev nic0
10.0.20.0/24 dev nic0 proto kernel scope link src 10.0.20.10
```

---

## الخطوة 7 — خلّي fw راوتر
```
sudo ip netns exec fw sysctl -w net.ipv4.ip_forward=1
```
- هذا يشغّل الـ forwarding **بس داخل fw**. الـ host يبقى على حاله.
- تأكد: `cat /proc/sys/net/ipv4/ip_forward` على الـ host → يبقى `0`.

---

## الخطوة 8 — الاختبار اليدوي
```
sudo ip netns exec internet ping -c2 10.0.20.10
```
**المتوقع:**
```
64 bytes from 10.0.20.10: icmp_seq=1 ttl=63 time=0.051 ms
2 packets transmitted, 2 received, 0% packet loss
```
`ttl=63` (مو 64) = الباكت عبر راوتر واحد (fw) نقّص الـ TTL بواحد. هذا دليل إنه مر بـ fw.

```
sudo ip netns exec internet traceroute -n 10.0.30.10
```
**المتوقع:** قفزة 1 = `203.0.113.1` (fw) ، قفزة 2 = `10.0.30.10`.

**الأهم — ماكو طريق للإنترنت الحقيقي:**
```
sudo ip netns exec dmz ping -c1 -W1 8.8.8.8
```
**المتوقع:** `From 10.0.20.1 icmp_seq=1 Destination Net Unreachable`
يعني fw نفسه گال "ما أعرف طريق". لأن fw ما عنده default route وماكو أي كيبل للـ host.

---

## الخطوة 9 — التوأم
نفس كل الأوامر بالضبط، بس الأسماء تبدي بـ `twin_` (`twin_fw`, `twin_dmz`, ...).
هنا نستخدم السكربت:
```
sudo ./scripts/stage1_network.sh twin
```
**ليش نفس العناوين ما تتعارض؟** لأن كل namespace عنده جدول راوتات خاص. 10.0.20.10 بـ `dmz`
و 10.0.20.10 بـ `twin_dmz` شي مختلف تماماً، مثل بيتين بنفس رقم الدار بمدينتين.

**إثبات العزل:**
```
sudo ip -n twin_fw -o link show | grep -o 'link-netns [^ ]*'
```
**المتوقع:** كلها `twin_...` — ماكو ولا كيبل يروح للشبكة الأصلية.

---

## السكربت السريع (بعد الـ reboot)
```
sudo ./scripts/stage1_network.sh          # يبني الأصلية + التوأم
sudo ./tests/stage1_test.sh               # 94 فحص PASS/FAIL، يطبع التقدم [1/5]..[5/5]
sudo ./tests/stage1_diag.sh               # تشخيص تأخير dmz بعد down/up (~20 ثانية)
sudo ./cleanup.sh                         # يمسح بس اللي سويناه، آمن تشغله مرتين
```
السكربت يستخدم **نفس الأوامر** اللي كتبتها بإيدك، بس بمتغير `P` (فارغ أو `twin_`).
الأسماء والعناوين بملف واحد: `scripts/lab.conf`.

---

## أسئلة الدكتور المتوقعة

**1) ليش namespaces مو VMs أو Docker؟**
الـ namespace يعزل الـ network stack كامل (interfaces، راوتات، nftables، conntrack) وهو خفيف جداً،
فنقدر نشغّل 16 "جهاز" بـ VM واحدة. Docker نفسه مبني على namespaces. بس انتبه: الـ namespace
**ما يعزل الملفات ولا اليوزرات** — لهذا نستخدم `/srv/corp` و `/srv/corp_twin` ويوزرات `lab_`.

**2) شلون تثبت إن المختبر ما يوصل للإنترنت الحقيقي؟**
ثلاث أدلة: (أ) ماكو أي veth بالـ host (`ip -br link` بالـ host بس lo/eth0/eth1).
(ب) fw ما عنده default route، فيرد بـ `Net Unreachable`. (ج) الـ host نفسه `ip_forward=0`
وما لمسناه. الفحص الآلي يجرّب 8.8.8.8 وبوابة الـ VM وعنوان eth1 من كل namespace.

**3) ليش ping بين hr و finance ما يمر بالفايروول؟**
لأن الاثنين بنفس الـ subnet ويحچون عبر الـ bridge (layer 2). nftables بـ chain forward يشوف بس
الترافيك المروّت (layer 3). الـ micro-segmentation بالمشروع بين الـ zones. لو نريد نمنع داخل الـ zone
نحتاج nftables بعائلة `bridge` أو نخلي كل جهاز بـ subnet خاص.

**4) ليش الفحص "dmz works again" فشل مرة وحدة ونجح بالمرة الثانية؟**
مو مشكلة link ولا route. السبب **ARP**:
1. الفحص يطفي `nic0` بـ dmz ويبعث ping. `fw` يسأل بـ ARP "منو 10.0.20.10؟" وما أحد يجاوب،
   فالإدخال يبقى `INCOMPLETE`.
2. نشغّل dmz. بس `fw` ما يسأل من جديد إلا بموعد المحاولة الجاية: `retrans_time_ms=1000` (كل ثانية).
3. الفحص القديم كان ينتظر ثانية وحدة بس (`ping -W1`)، والرد يوصل تقريباً بعد 0.5–1.1 ثانية،
   فأحياناً يلحق وأحياناً لا (فحص متقطع = flaky).

**الدليل:** `sudo ./tests/stage1_diag.sh` على الـ VM الحقيقية: 20/20 رجع الاتصال، 18/20 تأخروا،
وكلهم `fw ARP: INCOMPLETE` ثم `REACHABLE`، واثنين عبروا الثانية (1117ms و 1020ms).
الـ link كان `LOWER_UP` والـ route موجود. وبالـ sandbox، لما مسحنا الـ ARP بعد الـ up صار أول ping ينجح 10/10، وبدون مسح 0/10.

**الإصلاح:** الفحص ينتظر رجوع الاتصال **بحد أقصى 5 ثواني** ويطبع المدة، مثلاً
`PASS ... works again (waited 640 ms, max 5000)`. إذا ما رجع خلال 5 ثواني يبقى FAIL.
**ما مسحنا الـ ARP**، لأن هذا يخفي سلوك الشبكة الحقيقي. نريد الفحص يقيس الواقع، مو يجمّله.

**بالمناسبة:** الفحص يرجّع dmz شغال لو ضغطت Ctrl+C (`trap`). الرسالة تنطبع على fd 3 (نسخة من
الشاشة الأصلية)، لأن الـ Ctrl+C غالباً يجي وهو داخل `ping ... >/dev/null`، وبهاي الحالة رسالة الـ trap كانت تروح لـ /dev/null.

## طلبين تغيير مباشرة (للتمرين)
1. "ضيف client رابع اسمه `sales` بعنوان 10.0.10.14 بالـ users zone."
   (namespace جديد + veth + `master br-users` + IP + route. ولا تنسى تضيفه بـ `lab.conf` حتى cleanup يمسحه.)
2. "خلّي الـ mgmt zone تستخدم 10.0.98.0/24 بدل 10.0.99.0/24." غيّر بـ `lab.conf`، شغّل cleanup ثم build، ثم الفحص.

## تمرين كسر وتصليح
```
sudo ./drills/stage1_break.sh
```
التلميحات: `drills/stage1_hints.md` — الحل: `drills/stage1_solution.md` (لا تفتحه قبل ما تحاول).

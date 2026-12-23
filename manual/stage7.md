# Stage 7 — البناء السريع والعرض

## الهدف
- سكربت واحد يبني كل المختبر بالترتيب (لأن الـ namespaces تختفي بعد reboot).
- شاشة حالة وحدة تگلك: كل شي شغّال لو لا، قبل ما توقف قدام الدكتور.
- سكربت العرض: `manual/demo.md` (10 دقائق، أوامر تكتبها بالإيد).

## الملفات
| الملف | شنو |
|---|---|
| `scripts/stage7_demo.sh` | `build` (يبني 1-5) و `status` (فحص سريع) |
| `manual/demo.md` | سيناريو العرض خطوة بخطوة ويه التوقيت |
| `run_all_tests.sh` | يبني كلشي ويشغّل فحص كل مرحلة ويطبع جدول |

## الخطوة 1 — البناء بعد reboot
```
sudo ./scripts/stage7_demo.sh build
```
**المتوقع (حقيقي من الـ sandbox):** كل سطر `OK` ويه وقته بالملي ثانية، ثم شاشة الحالة:
```
  OK      1 network: namespaces (original + twin)          516 ms
  OK      3 Suricata inline in fw (fail-closed)            777 ms
  OK      5 twin = copy of the original                   1537 ms
...
READY for the demo
```
- يرفض يبني إذا المختبر موجود (يگلك شغّل `cleanup.sh` أول). السبب: ما نبني فوق بناء.
- اللوگ الكامل بـ `state/stage7_build.log`.

## الخطوة 2 — فحص الحالة
```
sudo ./scripts/stage7_demo.sh status
```
**المتوقع:** 16 namespace، بصمتين تطابقان المعتمد، Suricata شغّال بالاثنين، كل البورتات مفتوحة،
وقائمة الإصلاحات المطبّقة على الأصلي، وآخر سطر `READY for the demo`.

**ليش مهم:** لو خدمة طاحت، أو Suricata وگف (يعني الترافيك المفتوح ينقطع، fail-closed)،
الشاشة تگلك `PROBLEM` بالسطر المحدد قبل ما تبدأ العرض.

## الخطوة 3 — كل الفحوصات ويه جدول
```
sudo ./cleanup.sh && sudo ./run_all_tests.sh
```
**المتوقع (حقيقي من الـ sandbox، الوقت يفرق على الـ VM):**
```
stage      passed   failed  skipped     time
stage 1        94        0        0       1s
stage 2        30        0        0      22s
stage 3        17        0        0      30s
stage 4        24        0        6       7s
stage 5        26        0        2      13s
stage 6        21        0        0     171s
stage 7     ready        0        -        -
```
- **فحص مرحلة 1 قبل الفايروول:** لأنه يفحص المرور العادي بين المناطق، واللي الفايروول
  بعدين يمنعه عمداً.
- **مرحلة 6 تطبّق إصلاح على الأصلي بـ `yes` تلقائي ثم ترجعه** (مكتوب برأس السكربت).

## تمرين كسر وتصليح
```
sudo ./drills/stage7_break.sh
```
تلميحات: `drills/stage7_hints.md`. الحل: `drills/stage7_solution.md`.

## نصيحة للعرض
- افتح الـ `status` بترمنل، والعرض بترمنل ثاني.
- لو شي طاح وسط العرض: `sudo ./scripts/stage7_demo.sh status` يوريك وين بالضبط.

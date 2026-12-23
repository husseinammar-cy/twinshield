# Stage 4 — الصلاحيات والبورتال

## الهدف
- **صلاحيات لينكس:** groups، SGID، sticky bit، ACLs، وprofile واحد لـ AppArmor.
- **البورتال:**
  - الباسوردات PBKDF2، ويبي lockout و TOTP وأدوار.
  - الـ login يضيف IP الموظف لـ set الدور مالته بالفايروول مع timeout، والـ logout يشيله.
- **helper صغير** بالـ `fw`: هو الطريق **الوحيد** من البورتال للفايروول.
- **auditd** يراقب الملفات الحساسة.

> **مهم:** الـ namespaces ما تعزل اليوزرات ولا الملفات. لهذا كل اليوزرات تبدي بـ `lab_`،
> والملفات الأصلية بـ `/srv/corp` والتوأم بـ `/srv/corp_twin`. كل البيانات **وهمية**.

## الملفات
| الملف | شنو |
|---|---|
| `app/labauth.py` | PBKDF2 + TOTP (مكتبة بايثون عادية) |
| `app/seed_users.json` | بيانات وهمية: يوزرات البورتال وباسوردات الفحص |
| `app/seed_db.py` | يسوي قواعد البيانات |
| `app/portal.py` | البورتال (dmz:8080)، بيه ثغرة SQLi **مقصودة** بـ `/search` |
| `app/helper.py` | helper بالـ fw (unix socket) |
| `app/db_service.py` | خدمة قاعدة البيانات (servers:5432) |
| `app/admin_shell.py` | خدمة إدارة صغيرة (servers:2222)، تقرا الملفات **كيوزر lab_** |
| `apparmor/lab_portal` | profile الـ AppArmor للبورتال |
| `scripts/stage4_data.sh` | المجلدات والكود والبيانات الوهمية |
| `scripts/stage4_host.sh` | اليوزرات، الصلاحيات، ACL، AppArmor، auditd (**root حقيقي بس**) |
| `scripts/stage4_services.sh` | `start` / `stop` للخدمات |
| `tests/stage4_test.sh` | 30 فحص (6 منها تحتاج root حقيقي) |

**قبل ما تبدي:** Stage 3 شغال (`sudo ./tests/stage3_test.sh` → 0 failed).

> **صراحة:** الأجزاء المؤشرة **(غير مختبر)** ما گدرت أجربها بالـ sandbox، لأن الـ sandbox
> ما يگدر يسوي يوزرات لينكس حقيقية ولا يحمّل AppArmor ولا auditd. الناتج المكتوب بيها هو المتوقع،
> **مو ناتج حقيقي**. أول تشغيل إلك هو الاختبار الحقيقي.

---

## الخطوة 1 — المجلدات والبيانات الوهمية
```
sudo ./scripts/stage4_data.sh
ls /srv/corp
```
**المتوقع:** `seeded /srv/corp: 6 portal users, 2 admin-shell users`
والمجلدات: `app db finance hr log portal servers share shared`

---

## الخطوة 2 — groups ويوزرات (غير مختبر)
```
sudo groupadd --system lab_hr
sudo useradd --system --no-create-home --shell /usr/sbin/nologin --groups lab_hr,lab_staff lab_hr1
id lab_hr1
```
- `--system` = حساب نظام (UID صغير)، مو موظف يسجل دخول.
- `--no-create-home` = بدون مجلد home.
- `--shell /usr/sbin/nologin` = ما يگدر يفتح shell.
- `--groups` = المجاميع الإضافية.

**المتوقع (مثال):** `uid=9xx(lab_hr1) gid=9xx(lab_hr1) groups=9xx(lab_hr1),9yy(lab_hr),9zz(lab_staff)`

السكربت يسوي الباقي: `lab_finance`، `lab_it`، `lab_staff`، و`lab_fin1`، `lab_it1`، `lab_portal`، `lab_files`، `lab_db`، `lab_svc_report`.

---

## الخطوة 3 — SGID على مجلد القسم (غير مختبر)
```
sudo chown root:lab_hr /srv/corp/hr
sudo chmod 2770 /srv/corp/hr
stat -c '%A %U:%G' /srv/corp/hr
```
- `2770`:
  - `2` = SGID
  - `7` = rwx للمالك
  - `7` = rwx للـ group
  - `0` = ولا شي للباقين
- **المتوقع:** `drwxrws--- root:lab_hr`. حرف `s` مكان `x` مال الـ group.

**جرّب:**
```
sudo setpriv --reuid lab_hr1 --regid lab_hr1 --init-groups touch /srv/corp/hr/a.txt
ls -l /srv/corp/hr/a.txt
```
**المتوقع:** الـ group = `lab_hr` (مو `lab_hr1`). هذا فائدة SGID: كل ملفات القسم تبقى للقسم.

---

## الخطوة 4 — sticky bit على المجلد المشترك (غير مختبر)
```
sudo chown root:lab_staff /srv/corp/shared
sudo chmod 3770 /srv/corp/shared        # 3 = SGID(2) + sticky(1)
stat -c '%A' /srv/corp/shared           # drwxrws--T
sudo setpriv --reuid lab_hr1 --regid lab_hr1 --init-groups touch /srv/corp/shared/hr_note.txt
sudo setpriv --reuid lab_fin1 --regid lab_fin1 --init-groups rm /srv/corp/shared/hr_note.txt
```
**المتوقع:** `rm: cannot remove ...: Operation not permitted`
**الشرح:** الكل يگدر يكتب بالمجلد، بس كل واحد يمسح **ملفاته بس**. `T` كبيرة يعني sticky موجود
بس الباقين ما عندهم `x`.

---

## الخطوة 5 — ACLs (وحدة منها زايدة عن قصد) (غير مختبر)
```
sudo setfacl -m u:lab_svc_report:x /srv/corp/finance
sudo setfacl -m u:lab_svc_report:r /srv/corp/finance/summary.csv
sudo setfacl -m u:lab_svc_report:r /srv/corp/finance/salaries.csv
getfacl -p /srv/corp/finance/salaries.csv
```
- `-m` = modify (ضيف أو عدّل).
- `u:lab_svc_report:r` = اليوزر هذا ياخذ قراءة، حتى لو مو بالـ group.

**المتوقع:**
```
# file: /srv/corp/finance/salaries.csv
# owner: lab_fin1
# group: lab_finance
user::rw-
user:lab_svc_report:r--
group::r--
mask::r--
other::---
```
- `mask` = أعلى صلاحية ممكنة لكل الـ named entries والـ group.
- السطرين الأولين **مطلوبين**: الـ report job يدخل المجلد ويقرا الـ summary.
- **الثالث زايد** (excessive): ليش حساب تقارير يقرا الرواتب؟ هاي الثغرة اللي المهاجم يستغلها
  بمرحلة 5، والحلقة تكتشفها بمرحلة 6.

---

## الخطوة 6 — AppArmor (غير مختبر)
```
less apparmor/lab_portal
sudo apparmor_parser -r apparmor/lab_portal
grep lab_portal /sys/kernel/security/apparmor/profiles
sudo aa-exec -p lab_portal -- cat /srv/corp/finance/summary.csv
```
- `apparmor_parser -r` = حمّل الـ profile (أو بدّله) بالـ kernel.
- `aa-exec -p lab_portal --` = شغّل الأمر داخل الـ profile.

**المتوقع:** `lab_portal (enforce)` ثم `Permission denied`، **حتى وانت root**.
هذا الفرق بين DAC (صلاحيات لينكس) و MAC (AppArmor): AppArmor يحدد شنو **البرنامج** يگدر يسوي، مو منو اليوزر.

**تأكد:** (فحص الـ syntax بدون تحميل، **مختبر**)
```
apparmor_parser -Q -K -T apparmor/lab_portal && echo PARSE OK
```

---

## الخطوة 7 — auditd (غير مختبر)
```
sudo systemctl start auditd
sudo auditctl -w /srv/corp/finance/salaries.csv -p r -k lab_salaries
sudo auditctl -w /srv/corp/finance -p a -k lab_finance_attr
sudo auditctl -l | grep lab_
sudo setpriv --reuid lab_svc_report --regid lab_svc_report --init-groups cat /srv/corp/finance/salaries.csv
sudo ausearch -k lab_salaries -ts recent -i | tail -5
```
- `-w PATH` = راقب هذا المسار.
- `-p r` = القراءة.
- `-p a` = تغيير الصفات (صلاحيات، مالك، ACL).
- `-k` = اسم نبحث بيه بعدين.

**المتوقع:** سطر بيه `name=/srv/corp/finance/salaries.csv` و `uid=lab_svc_report`.

---

## الخطوة 8 — PBKDF2 و TOTP (مختبر)
```
python3 app/labauth.py selftest
python3 app/labauth.py hash "Hr-Lab-7319!"
python3 app/labauth.py totp JBSWY3DPEHPK3PXP
```
**المتوقع:** `selftest OK`، بعدها salt و hash (يتغيرون كل مرة لأن الـ salt عشوائي)، بعدها رقم من 6 خانات.

- **PBKDF2:** يعيد الـ hash 100,000 مرة. تخمين واحد صار بطيء، فتخمين ملايين الباسوردات صعب.
  الـ salt يخلي نفس الباسورد يطلع إله hash مختلف بكل حساب.
- **TOTP:** `HMAC-SHA1(secret, floor(time/30))` → 6 أرقام. يتغير كل 30 ثانية.
  الفحص يقبل الخطوة اللي قبلها واللي بعدها (فرق ساعة بسيط).

---

## الخطوة 9 — شغّل الخدمات (مختبر)
```
sudo ./scripts/stage4_services.sh start
ls -l /run/selfheal/helper.sock
```
**المتوقع:**
```
  dmz: OPEN    10.0.20.10:8080
  servers: OPEN    10.0.30.10:5432
  servers: OPEN    10.0.30.10:8000
  servers: OPEN    10.0.30.10:2222
  helper socket: /run/selfheal/helper.sock
```
بالـ VM الـ socket يكون `srw-rw---- root lab_portal` (غير مختبر). بالـ sandbox طلع root بس، لأن ماكو group.

---

## الخطوة 10 — login → firewall set → access → logout (مختبر)
```
CODE=$(python3 app/labauth.py totp JBSWY3DPEHPK3PXP)
sudo ip netns exec hr curl -s -c /tmp/jar --data-urlencode user=hr1 --data-urlencode 'password=Hr-Lab-7319!' --data-urlencode otp=$CODE http://10.0.20.10:8080/login
sudo ip netns exec fw nft list set inet lab_base role_hr
sudo ip netns exec hr curl -s http://10.0.30.10:8000/hr/handbook.txt
sudo ip netns exec hr curl -s -b /tmp/jar -X POST http://10.0.20.10:8080/logout
sudo ip netns exec hr curl -s -m 3 -o /dev/null -w "%{http_code}\n" http://10.0.30.10:8000/hr/handbook.txt
```
**المتوقع (حقيقي من الـ sandbox):**
```
OK user=hr1 role=hr network=granted
		elements = { 10.0.10.11 timeout 15m expires 14m59s968ms }
HR handbook: 30 days leave per year.
logged out; network access removed
000
```

**ليش الـ logout يرد قبل ما يكلم الـ helper؟** لگينا هذا كـ bug حقيقي بالاختبار:
- الـ helper يمسح كل اتصالات الـ conntrack مال الـ IP.
- هذا يشمل اتصال طلب الـ logout نفسه.
- فالرد چان يضيع، والـ curl ينتظر 5 ثواني ويطلع فارغ.
- **الحل:** البورتال يرد أول، وبعدين يطلب السحب.

---

## الخطوة 11 — lockout و TOTP غلط (مختبر)
```
for i in 1 2 3 4 5; do sudo ip netns exec hr curl -s -d "user=lockme&password=WRONG&otp=0" http://10.0.20.10:8080/login; done
```
**المتوقع:** 4 مرات `bad login` وبعدها `account locked`. حتى الباسورد الصحيح يطلع `account locked for 299 s`.
فك القفل (للتمرين): `sudo sqlite3 /srv/corp/portal/portal.db "UPDATE users SET fails=0, locked_until=0 WHERE username='lockme'"`

---

## الخطوة 12 — الـ helper: شنو يرفض (مختبر)
```
sudo python3 tests/tools/helper_send.py /run/selfheal/helper.sock '{"op":"add","ip":"203.0.113.66","role":"it"}'
sudo python3 tests/tools/helper_send.py /run/selfheal/helper.sock '{"op":"add","ip":"10.0.10.12","role":"admin"}'
sudo python3 tests/tools/helper_send.py /run/selfheal/helper.sock '{"op":"add","ip":"10.0.10.12","role":"finance","timeout":"99d"}'
sudo ip netns exec fw nft list set inet lab_base role_finance
tail -3 /srv/corp/log/helper.log
```
**المتوقع:**
```
{"ok": false, "error": "ip not in users zone 10.0.10.0/24"}
{"ok": false, "error": "unknown role"}
{"ok": true, "error": "", "timeout": "15m"}
elements = { 10.0.10.12 timeout 15m ... }        ← مو 99d
2026-12-18 14:20:17 uid=0 req={...} res={...}
```

### إذا أحد اخترق البورتال، شنو يگدر يسوي بعد؟
**يگدر:**
1. يضيف **أي** client بـ 10.0.10.0/24 لأي دور من الثلاثة لمدة 15 دقيقة. مثلاً يعطي جهاز hr دور `it`،
   و `it` يوصل لكل بورتات الـ servers. **هذا أخطر شي باقي.**
2. يشيل صلاحية أي موظف (`del`) = حجب خدمة (DoS).
3. يغرق الـ helper بطلبات ويكبّر الـ log.
4. يقرا ويعدل `portal.db`: الـ hashes وأسرار TOTP. هو مالكها.

**ما يگدر:**
- يلمس `quarantine` أو `admin_tmp`.
- يضيف عناوين internet أو dmz.
- يغير القواعد أو يختار timeout أطول.
- يشغل أوامر بالـ fw.
- يقرا ملفات finance و hr (Unix permissions + AppArmor `deny`).

**تحسين ممكن:**
- الـ helper يقبل الدور بس إذا الـ IP هو الجهاز المسجل لهذا الموظف (asset list).
- أو يتأكد من توقيع (HMAC) من خدمة login منفصلة.

---

## السكربت السريع
```
sudo ./scripts/stage4_data.sh
sudo ./scripts/stage4_host.sh
sudo ./scripts/stage4_services.sh start
sudo ./tests/stage4_test.sh
```
**بالـ sandbox:** `24 passed, 0 failed, 6 skipped`. الـ 6 تحتاج root حقيقي، وبالـ VM المفروض تصير PASS.

## أسئلة الدكتور المتوقعة
**1) ليش PBKDF2 مو SHA256 عادي؟**
SHA256 سريع جداً، والـ GPU يجرب مليارات بالثانية. PBKDF2 يعيده 100,000 مرة، فكل تخمين أبطأ 100,000 مرة.
والـ salt يمنع الجداول الجاهزة (rainbow tables).

**2) الـ timeout بالـ set منو يقرره وليش؟**
الـ helper بس (15m). لو البورتال يقرره، البورتال المخترق يعطي نفسه 99 يوم. القاعدة: الطرف الأقل
ثقة (البورتال بالـ dmz) يطلب، والطرف الأكثر ثقة (fw) يقرر.

**3) ليش ACL مو بس groups؟**
الـ groups خشنة: إذا ضفنا `lab_svc_report` لـ `lab_finance`، يقرا **كل** ملفات المالية.
الـ ACL يعطي صلاحية دقيقة لملف واحد. بس هالدقة نفسها خطر: سهل تنسى ACL زايد (مثل salaries.csv)،
ولازم تراجعها بـ `getfacl -R`.

## طلبين تغيير مباشرة
1. "خلي الـ lockout بعد 3 محاولات بدل 5." عدّل `LOCK_AFTER` بـ `app/portal.py`، بعدها:
   `sudo ./scripts/stage4_data.sh && sudo ./scripts/stage4_host.sh && sudo ./scripts/stage4_services.sh start`
   (الـ data تنسخ الكود من جديد).
2. "خلي الـ timeout مال الدور 5 دقايق." عدّل `TIMEOUT` بـ `app/helper.py` وعيد التشغيل. تأكد بـ `nft list set`.

## تمرين كسر وتصليح (غير مختبر، يحتاج root حقيقي)
```
sudo ./drills/stage4_break.sh
```
تلميحات: `drills/stage4_hints.md`. الحل: `drills/stage4_solution.md`.

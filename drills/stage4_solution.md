# Drill 4 — الحل

**الخلل:** انشال الـ SGID من المجلد `/srv/corp/hr`. الصلاحيات صارت `drwxrwx---` بدل `drwxrws---`.

**ليش هذا يخرب؟**
- **وي SGID:** أي ملف جديد ياخذ group المجلد (`lab_hr`)، فكل موظفين الـ HR يگدرون يقرونه.
- **بدون SGID:** الملف ياخذ الـ primary group مال اللي سواه (`lab_hr1`)، وباقي الموظفين ما بيه.

**التشخيص:**
```
stat -c '%A %U:%G %n' /srv/corp/hr          # drwxrwx--- root:lab_hr  ← ماكو s
ls -l /srv/corp/hr/test1.txt                 # group = lab_hr1 مو lab_hr
```

**الإصلاح:**
```
sudo chmod g+s /srv/corp/hr                  # أو: sudo chmod 2770 /srv/corp/hr
sudo chgrp lab_hr /srv/corp/hr/test1.txt     # صلّح الملف اللي انعمل وقت الخلل
```

**التأكد:**
```
stat -c '%A' /srv/corp/hr                    # drwxrws---
sudo ./tests/stage4_test.sh                  # 0 failed
sudo rm /srv/corp/hr/test1.txt
```

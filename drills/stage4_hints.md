# Drill 4 — تلميحات

شغّل: `sudo ./drills/stage4_break.sh`
العَرَض: الملفات الجديدة بـ `/srv/corp/hr` ما يگدر يفتحها باقي موظفين الـ HR.

**تلميح 1:** سوّي ملف جديد كأنك lab_hr1 وشوف منو صاحبه ومنو الـ group مالته:
```
sudo setpriv --reuid lab_hr1 --regid lab_hr1 --init-groups touch /srv/corp/hr/test1.txt
ls -l /srv/corp/hr/test1.txt
```

**تلميح 2:** قارن الـ group اللي طلع بالـ group الأساسي (primary) لـ lab_hr1:
```
id lab_hr1
```

**تلميح 3:** شوف صلاحيات المجلد نفسه. وين حرف الـ `s`؟
```
stat -c '%A %U:%G %n' /srv/corp/hr
```

# Drill 6 — تلميحات

شغّل: `sudo ./drills/stage6_break.sh` ثم `sudo python3 selfheal/loop.py`
العَرَض: الحلقة توگف فوراً ("STOP ...").

**تلميح 1:** اقرا رسالة الـ STOP زين. هل المشكلة بالـ hash لو بالـ staff tests؟

**تلميح 2:** شغّل الـ staff tests بالتوأم وحدها، بدون أي fix:
```
sudo python3 selfheal/staff_tests.py twin
```
أي test فشل؟ شنو الخدمة اللي يحتاجها هذا الـ test؟

**تلميح 3:** هل الخدمة شغالة؟
```
sudo ip netns exec twin_servers python3 tests/tools/probe.py 10.0.30.10 5432
cat state/twin_services/db.pid ; ps -p $(cat state/twin_services/db.pid)
```

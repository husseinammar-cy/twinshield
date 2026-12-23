# Drill 6 — الحل

**الخلل:** خدمة قاعدة البيانات بالتوأم (`twin_servers:5432`) انطفت.

**ليش الحلقة وگفت؟** قبل أي إصلاح، الحلقة تشغل الـ staff tests (preflight).
`fin1: login + db SUMMARY` فشل. لو كملت، **كل** fix راح يبين وكأنه "يكسر الموظفين"،
وترفض حلول صحيحة. فالقاعدة: **ما تحكم على إصلاح بتوأم مريض.**

**التشخيص:**
```
sudo python3 selfheal/staff_tests.py twin           # FAIL fin1: login + db SUMMARY
sudo ip netns exec twin_servers python3 tests/tools/probe.py 10.0.30.10 5432   # BLOCKED (ConnectionRefusedError)
```
`ConnectionRefused` (مو Timeout): الباكت وصل بس ماكو برنامج يسمع. يعني المشكلة بالخدمة، مو بالفايروول.

**الإصلاح:**
```
sudo ./scripts/stage4_services.sh start twin
```
(أو `sudo ./scripts/stage5_twin.sh` يعيد بناء التوأم كله من الأصلي.)

**التأكد:**
```
sudo python3 selfheal/staff_tests.py twin           # كلها PASS (و SKIP بالـ sandbox بس)
sudo python3 selfheal/loop.py --no-apply            # تكمل لـ ROUND 1
```

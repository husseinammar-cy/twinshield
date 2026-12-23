# Drill 1 — الحل

**الخلل:** السكربت مسح الـ default route داخل `dmz`.

**ليش ping من fw يشتغل؟** لأن fw (10.0.20.1) بنفس شبكة dmz، فـ dmz يرد عليه مباشرة بدون راوتر.

**ليش ping من internet ما يشتغل؟** الطلب يوصل لـ dmz (تشوفه بالـ tcpdump)،
بس dmz ما عنده طريق لـ 203.0.113.0/24، فالرد ما يطلع أبداً. هذا اسمه مشكلة "طريق الرجوع".

**التشخيص:**
```
sudo ip -n dmz route
```
تطلع بس:
```
10.0.20.0/24 dev nic0 proto kernel scope link src 10.0.20.10
```
وماكو سطر `default via 10.0.20.1`.

**الإصلاح:**
```
sudo ip -n dmz route add default via 10.0.20.1
```

**التأكد:**
```
sudo ip netns exec internet ping -c2 10.0.20.10     # 2 received
sudo ./tests/stage1_test.sh                         # RESULT: ... 0 failed
```

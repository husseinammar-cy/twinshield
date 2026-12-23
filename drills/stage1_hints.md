# Drill 1 — تلميحات (لا تقرا الحل قبل ما تحاول)

شغّل: `sudo ./drills/stage1_break.sh`
العَرَض: من `internet` تسوي `ping 10.0.20.10` وما يجيك رد.

**تلميح 1:** جرّب نفس الـ ping من `fw` بدل `internet`. يشتغل لو لا؟ شنو يعني هذا؟

**تلميح 2:** الـ ping يحتاج طريقين: رايح وراجع. افتح ترمينالين:
```
sudo ip netns exec dmz tcpdump -ni nic0 icmp
sudo ip netns exec internet ping -c3 10.0.20.10
```
الطلب (echo request) يوصل لـ dmz؟ والرد (echo reply) يطلع؟

**تلميح 3:** `dmz` شلون يعرف يرجع الرد لـ 203.0.113.66؟ هذا العنوان مو بنفس شبكته.
شوف جدول الراوتات: `sudo ip -n dmz route`

الحل بملف منفصل: `drills/stage1_solution.md`

# Drill 2 — الحل

**الخلل:** عنوان `hr` (10.0.10.11) انضاف لـ `role_it` لمدة ساعة. مثل session منسية.
`role_it` يسمح لكل البورتات على servers، لهذا 2222 انفتح.

**ليش الـ hash ما تغيّر؟** لأن `nft -s -t` ما يطبع عناصر الـ sets. الـ hash يحمي القواعد بس،
والـ sets هي الطبقة الـ dynamic اللي تتغير مع كل login.

**التشخيص:**
```
sudo ip netns exec fw nft list set inet lab_base role_it
```
تشوف: `elements = { 10.0.10.11 timeout 1h expires 59m... }`

**الإصلاح (خطوتين، الثانية مهمة):**
```
sudo ip netns exec fw nft delete element inet lab_base role_it '{ 10.0.10.11 }'
sudo ip netns exec fw conntrack -D -s 10.0.10.11
```
الخطوة الثانية تقطع أي اتصال مفتوح. بدونها الاتصال القديم يبقى شغال (established).

**التأكد:**
```
sudo ip netns exec hr python3 tests/tools/probe.py 10.0.30.10 2222    # BLOCKED
sudo ./tests/stage2_test.sh                                           # 0 failed
```
لا تنسى توقف الـ listener: `sudo kill %1` أو `sudo pkill -f "echo_server.py 10.0.30.10 2222"`.

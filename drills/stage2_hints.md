# Drill 2 — تلميحات

شغّل: `sudo ./drills/stage2_break.sh`
العَرَض: `hr` يوصل لـ `servers:2222` وماكو أحد مسوي login.

**تلميح 1:** شغّل listener وجرّب:
```
sudo ip netns exec servers python3 tests/tools/echo_server.py 10.0.30.10 2222 &
sudo ip netns exec hr python3 tests/tools/probe.py 10.0.30.10 2222
```

**تلميح 2:** هل القواعد تغيّرت؟ قارن الـ hash:
```
sudo ip netns exec fw nft -s -t list table inet lab_base | sha256sum
cat state/base.sha256
```
إذا نفس الشي، القواعد سليمة. يعني المشكلة بالطبقة الـ dynamic.

**تلميح 3:** شوف محتوى الـ sets كلها:
```
sudo ip netns exec fw nft list set inet lab_base role_it
```

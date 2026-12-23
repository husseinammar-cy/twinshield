# Drill 3 — تلميحات

شغّل: `sudo ./drills/stage3_break.sh`
العَرَض: طلب الـ SQLi يرجعله رد، وSuricata شغال بس ما يسجل alert جديد.

**تلميح 1:** Suricata فعلاً شغال؟ وهل يستلم باكتات؟
```
sudo kill -0 $(cat state/fw/suricata.pid) && echo running
sudo ip netns exec fw nft list chain inet lab_base to_ips
```

**تلميح 2:** هل الـ baseline تغيّر؟
```
sudo ./scripts/base_hash.sh fw
cat state/base.sha256
```

**تلميح 3:** اقرا الـ forward chain مع أرقام القواعد (handle) بالترتيب:
```
sudo ip netns exec fw nft -a list chain inet lab_base forward
```
شنو أول قاعدة؟ وشنو يصير لباكت الـ HTTP request (هو باكت established)؟

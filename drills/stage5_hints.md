# Drill 5 — تلميحات

شغّل: `sudo ./drills/stage5_break.sh`
بعدها: `sudo ip netns exec twin_internet python3 attacker/attacker.py`
العَرَض: طرق `move_direct` صارت مفتوحة بالتوأم.

**تلميح 1:** هل الشبكة الأصلية هم مفتوحة؟ جرّب بأمان (probe بس، **مو** المهاجم):
```
sudo ip netns exec servers python3 tests/tools/probe.py 10.0.30.10 2222      # الخدمة شغالة؟
sudo ip netns exec internet python3 tests/tools/probe.py 10.0.30.10 2222     # من internet الأصلي
```

**تلميح 2:** التوأم لازم يكون **نسخة**. قارن البصمات:
```
sudo ./scripts/base_hash.sh fw
sudo ./scripts/base_hash.sh twin_fw
```

**تلميح 3:** إذا مختلفة، شوف الفرق:
```
diff <(sudo ip netns exec fw nft -s -t list table inet lab_base) <(sudo ip netns exec twin_fw nft -s -t list table inet lab_base)
```

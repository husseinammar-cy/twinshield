# Drill 7 — الحل

**الخلل:** عملية البورتال (`dmz:8080`) مقتولة.

**التشخيص:**
```
sudo ./scripts/stage7_demo.sh status
#   PROBLEM  portal 10.0.20.10:8080 closed
sudo ip netns exec dmz python3 tests/tools/probe.py 10.0.20.10 8080
#   BLOCKED ... ConnectionRefusedError   -> خدمة، مو فايروول
```

**الإصلاح (أبسط طريق، يرجّع كل الخدمات الطايحة):**
```
sudo ./scripts/stage4_services.sh start original
```
`start` يشغّل بس اللي مو شغّال (كل خدمة إلها pidfile)، فما يكرر الشغّالين.

**التأكد:**
```
sudo ./scripts/stage7_demo.sh status     # READY for the demo
```

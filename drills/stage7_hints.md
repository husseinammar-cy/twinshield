# Drill 7 — تلميحات

**تلميح 1:** شغّل `sudo ./scripts/stage7_demo.sh status`. أي سطر `PROBLEM`؟

**تلميح 2:** هل المشكلة بالشبكة لو بالخدمة؟ جرّب من نفس المنطقة:
```
sudo ip netns exec dmz python3 tests/tools/probe.py 10.0.20.10 8080
```
`ConnectionRefused` = الباكت وصل بس ماكو برنامج يسمع → خدمة طايحة، مو فايروول.

**تلميح 3:** الخدمات تنشغّل بـ `scripts/stage4_services.sh`. شلون ترجّع البورتال
بدون ما تعيد بناء كلشي؟

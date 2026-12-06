# حالة الإصدار والتحقق

آخر لقطة تحقق: 2026-12-06

## أحدث بناء Android Release متحقق منه
- الفرع: `feat/central-api-foundation`
- الالتزام المبني: `7fc6267939a7f36f8c14779fa91b182ae1991a48`
- Flutter CI: ناجح بالكامل (Analyze, Test, Android Release build, artifact upload).
- التشغيل: https://github.com/meteo2026net-oss/SmartShopManager/actions/runs/47644406802
- Artifact: `smartshopmanager-android-release`
- Artifact ID: `15986065319`
- الحجم: 24,443,368 bytes
- SHA-256: `83f8d32b04d15612d276c510661cff289e23a0ffa0306e38a95cfbb644b2d3c8`
- صلاحية Artifact حسب GitHub: حتى 2027-03-06.

## أحدث تحقق متكامل لرأس PR
- الالتزام: `312a1ec33054b743f3de9d03714509a6c67c3ccc`
- Backend CI: ناجح؛ اختبارات الخادم وترحيلات PostgreSQL نجحت.
- التشغيل: https://github.com/meteo2026net-oss/SmartShopManager/actions/runs/47645814805
- Flutter CI: ناجح؛ التحليل والاختبارات وبناء Android Release ورفع Artifact نجحت.
- التشغيل: https://github.com/meteo2026net-oss/SmartShopManager/actions/runs/47645814814
- Artifact لهذا التشغيل: `smartshopmanager-android-release`, ID `15985734484`, الحجم 24,443,378 bytes.

## حدود الإصدار
هذه ملفات بناء Release متحققة آلياً، وليست إصداراً إنتاجياً نهائياً. لم يتم التحقق من تثبيت APK على أجهزة فعلية أو توقيع متجر نهائي أو نشر Backend إنتاجي. ما زالت المزامنة ثنائية الاتجاه وحل التعارضات، وتغطية بعض عمليات المخزون والمرتجعات، والتسويات والإقفال المحاسبي، واستكمال ضوابط التشغيل والنشر مطلوبة.

لا تضع عنوان API وهمياً في البناء: التطبيق يتطلب عنوان Backend منشوراً عبر `API_BASE_URL` لتفعيل وضع الخادم البعيد.

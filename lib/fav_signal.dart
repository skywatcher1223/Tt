// fav_signal.dart — إشعار خفيف بأن المفضلة تغيّرت من خارج HomePage (مثلاً من مشغّل القنوات).
// HomePage يحتفظ بنسخة المفضلة في الذاكرة؛ هذا الإشعار يجعله يعيد قراءتها من SharedPreferences فوراً
// بدل أن يعرض نسخة قديمة أو يعيد كتابتها فوق تغيير المشغّل.
import 'package:flutter/foundation.dart';

import 'ha_service.dart';

class FavSignal {
  FavSignal._();
  static final ValueNotifier<int> changed = ValueNotifier<int>(0);
  static void notify() => changed.value++;
}

/// طلب تحديث كتالوج القنوات من خارج HomePage (صفحة التفضيلات). HomePage يسجّل معالجه هنا.
class CatalogSignal {
  CatalogSignal._();
  static Future<int> Function()? handler;

  /// يُحدّث القنوات ويُرجع عددها، أو null عند الفشل.
  static Future<int?> refresh() async {
    final h = handler;
    try {
      if (h != null) return await h();
      return (await HaService.channels(force: true)).length;
    } catch (_) {
      return null;
    }
  }
}

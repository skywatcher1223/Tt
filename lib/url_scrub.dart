// url_scrub.dart — روابط البثّ فيها بيانات دخول، فلا تُحفظ في التخزين المحلي ولا تُرفع للمزامنة.
// - clean(): ينسخ العنصر بدون حقول الروابط.
// - fp(): بصمة قصيرة للرابط (بدل حفظ الرابط نفسه) لتذكّر المصدر الذي اختاره المستخدم.
// - run(): تنظيف لمرة واحدة للبيانات القديمة المحفوظة قبل هذا الإصدار.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class UrlScrub {
  UrlScrub._();

  static const keys = <String>['primary_url', 'active_url', 'alt_url_1', 'alt_url_2', 'alt_url_3'];
  static const _flag = 'urls_scrubbed_v1';

  static Map<String, dynamic> clean(Map m) => <String, dynamic>{
        for (final e in m.entries)
          if (!keys.contains('${e.key}')) '${e.key}': e.value,
      };

  /// FNV-1a 32-bit: ثابتة بين مرات التشغيل (على عكس hashCode).
  static String fp(String url) {
    var h = 0x811c9dc5;
    for (final c in url.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xFFFFFFFF;
    }
    return 'fp${h.toRadixString(16)}';
  }

  /// يمسح الروابط من «تابع المشاهدة» والمفضلة ومصادر التشغيل المحفوظة سابقاً. مرة واحدة فقط.
  static Future<void> run() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (p.getBool(_flag) == true) return;
      for (final k in const ['cw', 'vod_favs']) {
        final list = p.getStringList(k);
        if (list == null || list.isEmpty) continue;
        final out = <String>[];
        for (final s in list) {
          out.add(s.contains('_url') ? _scrubJson(s) : s);
        }
        await p.setStringList(k, out);
      }
      for (final k in p.getKeys().where((k) => k.startsWith('srv_')).toList()) {
        await p.remove(k); // كانت تحفظ الرابط الكامل
      }
      await p.setBool(_flag, true);
    } catch (_) {
      // التنظيف تحسين؛ فشله لا يكسر التطبيق، ويُعاد في التشغيل التالي
    }
  }

  static String _scrubJson(String s) {
    try {
      final d = jsonDecode(s);
      return d is Map ? jsonEncode(clean(d)) : s;
    } catch (_) {
      return s;
    }
  }
}

// disk_cache.dart — كاش على القرص لقوائم الأفلام والمسلسلات (عرض فوري ثم تحديث في الخلفية).
// روابط البثّ لا تُحفظ أبداً (انظر url_scrub.dart): كل عنصر يمرّ عبر scrub() قبل الكتابة.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'url_scrub.dart';

class DiskCache {
  DiskCache._();

  static const _prefix = 'cache_';

  static Future<File> _file(String key) async {
    final d = await getApplicationSupportDirectory();
    return File('${d.path}/$_prefix$key.json');
  }

  /// يمسح كل ملفات الكاش ويُرجع عدد البايتات المحرَّرة.
  static Future<int> clearAll() async {
    var freed = 0;
    try {
      final d = await getApplicationSupportDirectory();
      await for (final e in d.list()) {
        if (e is File && e.uri.pathSegments.last.startsWith(_prefix)) {
          try {
            freed += await e.length();
            await e.delete();
          } catch (_) {}
        } else if (e is Directory && e.uri.pathSegments.where((x) => x.isNotEmpty).last.startsWith(_prefix)) {
          try {
            await for (final f in e.list(recursive: true)) {
              if (f is File) freed += await f.length();
            }
            await e.delete(recursive: true);
          } catch (_) {}
        }
      }
    } catch (_) {}
    return freed;
  }

  static dynamic _dec(String s) => jsonDecode(s);
  static String _enc(Object? o) => jsonEncode(o);

  /// نسخة العناصر بدون حقول الروابط.
  static List<Map<String, dynamic>> scrub(Iterable<Map<String, dynamic>> items) => <Map<String, dynamic>>[for (final m in items) UrlScrub.clean(m)];

  static Future<void> write(String key, Object? data) async {
    try {
      final body = await compute(_enc, <String, Object?>{'t': DateTime.now().millisecondsSinceEpoch, 'd': data});
      await (await _file(key)).writeAsString(body, flush: true);
    } catch (_) {} // الكاش تحسين؛ فشله لا يكسر شيئاً
  }

  /// يرجع المحتوى المحفوظ، أو null إن لم يوجد أو تجاوز العمر المسموح.
  static Future<dynamic> read(String key, {Duration maxAge = const Duration(days: 7)}) async {
    try {
      final f = await _file(key);
      if (!await f.exists()) return null;
      final s = await f.readAsString();
      final m = s.length > 20000 ? await compute(_dec, s) : jsonDecode(s);
      if (m is! Map) return null;
      final t = (m['t'] as num?)?.toInt() ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - t > maxAge.inMilliseconds) return null;
      return m['d'];
    } catch (_) {
      return null;
    }
  }

  /// يمسح كل الكاش (عند تسجيل الخروج أو انتهاء الجلسة).
  static Future<void> clear() => clearAll(); // نفس السلوك السابق؛ clearAll تُرجع أيضاً حجم المحرَّر
}

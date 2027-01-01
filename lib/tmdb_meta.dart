import 'dart:async';

import 'ha_service.dart';

/// بيانات TMDB لأعمال كل المصادر: تُجمع الطلبات المتقاربة في طلب واحد للسيرفر.
class TmdbMeta {
  TmdbMeta._();

  static final Map<String, Map<String, dynamic>> _cache = <String, Map<String, dynamic>>{};
  static final Map<String, Completer<Map<String, dynamic>>> _waiting = <String, Completer<Map<String, dynamic>>>{};
  static final List<MapEntry<String, Map<String, dynamic>>> _queue = <MapEntry<String, Map<String, dynamic>>>[];
  static Timer? _timer;

  /// ترجع {} إن لم يوجد تطابق أو تعذّر الاتصال.
  static Future<Map<String, dynamic>> get(Map<String, dynamic> item) {
    final query = <String, dynamic>{
      'name': '${item['name'] ?? ''}',
      'year': int.tryParse('${item['year'] ?? ''}') ?? 0,
      'kind': '${item['kind'] ?? 'movie'}',
      'tmdb_id': '${item['tmdb_id'] ?? item['tmdbId'] ?? ''}',
    };
    final key = query.values.join('|');
    final hit = _cache[key];
    if (hit != null) return Future.value(hit);
    final running = _waiting[key];
    if (running != null) return running.future;
    final done = _waiting[key] = Completer<Map<String, dynamic>>();
    _queue.add(MapEntry(key, query));
    _timer ??= Timer(const Duration(milliseconds: 120), _flush);
    return done.future;
  }

  static void _flush() {
    _timer = null;
    while (_queue.isNotEmpty) {
      final part = _queue.take(20).toList();
      _queue.removeRange(0, part.length);
      _send(part);
    }
  }

  static Future<void> _send(List<MapEntry<String, Map<String, dynamic>>> part) async {
    List<dynamic> results = const [];
    var ok = false;
    try {
      final j = await HaService.tmdbBatch([for (final e in part) e.value]).timeout(const Duration(seconds: 12));
      if (j['success'] == true && j['results'] is List) {
        results = j['results'] as List;
        ok = true;
      }
    } catch (_) {}
    for (var i = 0; i < part.length; i++) {
      final r = i < results.length ? results[i] : null;
      final data = r is Map ? Map<String, dynamic>.from(r) : <String, dynamic>{};
      if (ok && r != false) _cache[part[i].key] = data; // false = خطأ مؤقت، نعيد المحاولة لاحقاً
      _waiting.remove(part[i].key)?.complete(data);
    }
  }
}

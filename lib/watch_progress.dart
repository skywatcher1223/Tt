// watch_progress.dart — حفظ موضع المشاهدة للأفلام والمسلسلات (صف «تابع المشاهدة»).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class WatchProgress {
  WatchProgress._();

  static const _key = 'cw';
  static const _fields = [
    'id', 'name', 'category', 'logo_url', 'year', 'rating', 'lang',
    'views', 'plot', 'backdrop_url', 'runtime', 'genres', 'tmdb_id', 'kind', 'series_id', 'stream_id', 'container_extension',
    'series_row_id', 'series_name', 'season', 'episode_num', 'title', 'duration_secs', '_source_refs',
  ];

  // ---- لقطة آخر مشهد توقّفت عنده (صورة بطاقة «تابع المشاهدة») — محلية فقط ولا تُزامَن.
  static String? _thumbDirPath;

  static Future<String> _thumbDir() async {
    final d = await getApplicationSupportDirectory();
    final t = Directory('${d.path}/cache_cw_thumbs'); // الاسم يبدأ بـ cache_ فيُمسح مع الذاكرة المؤقتة
    if (!await t.exists()) await t.create(recursive: true);
    return _thumbDirPath = t.path;
  }

  static String _safe(dynamic id) => '$id'.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');

  /// ملف اللقطة إن وُجد (متزامن: يعمل بعد أول استدعاء لـ list()).
  static File? thumbFor(dynamic id) {
    final d = _thumbDirPath;
    if (d == null) return null;
    final f = File('$d/${_safe(id)}.png');
    try {
      return f.existsSync() ? f : null;
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveThumb(dynamic id, Uint8List bytes) async {
    try {
      final f = File('${await _thumbDir()}/${_safe(id)}.png');
      await f.writeAsBytes(bytes, flush: true);
      await FileImage(f).evict(); // وإلا تبقى الصورة القديمة في ذاكرة الصور
    } catch (_) {}
  }

  static Future<void> deleteThumb(dynamic id) async {
    try {
      final f = File('${await _thumbDir()}/${_safe(id)}.png');
      if (await f.exists()) {
        await FileImage(f).evict();
        await f.delete();
      }
    } catch (_) {}
  }

  /// العناصر غير المكتملة، الأحدث أولاً (كل عنصر فيه _pos و _dur بالمللي ثانية).
  static Future<List<Map<String, dynamic>>> list() async {
    try {
      await _thumbDir();
    } catch (_) {}
    final p = await SharedPreferences.getInstance();
    final out = <Map<String, dynamic>>[];
    for (final s in p.getStringList(_key) ?? const <String>[]) {
      try {
        out.add(Map<String, dynamic>.from(jsonDecode(s) as Map));
      } catch (_) {}
    }
    return out;
  }

  /// يحذف عناصر من السجل (وموضعها ولقطتها). تُسجَّل كمنتهية كي لا تعيدها المزامنة من جهاز آخر.
  static Future<void> remove(Iterable<dynamic> ids) async {
    final gone = ids.map((e) => '$e').toSet();
    if (gone.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    final keep = <String>[];
    for (final s in p.getStringList(_key) ?? const <String>[]) {
      try {
        if (gone.contains('${(jsonDecode(s) as Map)['id']}')) continue;
        keep.add(s);
      } catch (_) {}
    }
    await p.setStringList(_key, keep);
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final id in gone) {
      await p.remove('pos_$id');
      await p.remove('dur_$id');
      await _markFinished(p, id, now);
      await deleteThumb(id);
    }
  }

  static Future<int> position(dynamic id) async {
    final p = await SharedPreferences.getInstance();
    return p.getInt('pos_$id') ?? 0;
  }

  static const _doneKey = 'done_eps';
  static const finKey = 'fin_map'; // {id: وقت الإكمال} — تقرأها المزامنة

  static Future<void> _markFinished(SharedPreferences p, String id, int ts) async {
    Map<String, dynamic> m = <String, dynamic>{};
    try {
      m = Map<String, dynamic>.from(jsonDecode(p.getString(finKey) ?? '{}') as Map);
    } catch (_) {}
    m[id] = ts;
    if (m.length > 3000) {
      final keep = m.entries.toList()..sort((a, b) => (b.value as num).compareTo(a.value as num));
      m = <String, dynamic>{for (final e in keep.take(3000)) e.key: e.value};
    }
    await p.setString(finKey, jsonEncode(m));
  }

  /// معرّفات الحلقات التي أُكملت مشاهدتها.
  static Future<Set<String>> doneSet() async {
    final p = await SharedPreferences.getInstance();
    return (p.getStringList(_doneKey) ?? const <String>[]).toSet();
  }

  /// آخر حلقة شوهدت من مسلسل (مكتملة أو لا): {id, finished} أو null.
  static Future<Map<String, dynamic>?> lastEpisode(dynamic seriesRowId) async {
    final p = await SharedPreferences.getInstance();
    final v = p.getString('lastep_$seriesRowId');
    if (v == null) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(v) as Map);
    } catch (_) {
      return null;
    }
  }

  /// نسبة ما شوهد من الحلقة/الفيلم (0..1) لشريط التقدّم.
  static Future<Map<String, double>> fractions(Iterable<dynamic> ids) async {
    final p = await SharedPreferences.getInstance();
    final out = <String, double>{};
    for (final id in ids) {
      final pos = p.getInt('pos_$id') ?? 0, dur = p.getInt('dur_$id') ?? 0;
      if (pos > 0 && dur > 0) out['$id'] = (pos / dur).clamp(0.0, 1.0);
    }
    return out;
  }

  static Future<void> save(Map<String, dynamic> item, int posMs, int durMs) async {
    if (durMs <= 0 || posMs < 30000) return; // أقل من 30 ثانية: لا نحفظ
    final p = await SharedPreferences.getInstance();
    final id = '${item['id']}';
    final isEp = item['kind'] == 'episode';
    final sid = '${item['series_row_id']}';
    // صف «تابع المشاهدة»: عنصر واحد لكل مسلسل (آخر حلقة فقط)
    final others = (p.getStringList(_key) ?? <String>[]).where((s) {
      try {
        final m = jsonDecode(s) as Map;
        if ('${m['id']}' == id) return false;
        if (isEp && m['kind'] == 'episode' && '${m['series_row_id']}' == sid) return false;
        return true;
      } catch (_) {
        return false;
      }
    }).toList();
    final finished = posMs > durMs - 90000 || posMs > durMs * 0.97;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (isEp) await p.setString('lastep_$sid', jsonEncode(<String, dynamic>{'id': id, 'finished': finished, 'ts': now}));
    if (finished) {
      await _markFinished(p, id, now); // شاهد إكمال: يمنع المزامنة من إعادة العنصر من جهاز آخر
      await p.remove('pos_$id');
      await p.remove('dur_$id');
      await p.setStringList(_key, others);
      await deleteThumb(id);
      if (isEp) {
        final done = (p.getStringList(_doneKey) ?? <String>[]).where((e) => e != id).toList()..add(id);
        await p.setStringList(_doneKey, done.length > 3000 ? done.sublist(done.length - 3000) : done);
      }
      return;
    }
    await p.setInt('pos_$id', posMs);
    await p.setInt('dur_$id', durMs);
    final m = <String, dynamic>{
      for (final k in _fields) k: item[k],
      '_pos': posMs,
      '_dur': durMs,
      '_ts': DateTime.now().millisecondsSinceEpoch,
    };
    others.insert(0, jsonEncode(m));
    await p.setStringList(_key, others.take(12).toList());
  }
}

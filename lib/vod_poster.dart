/// اختيار موحّد لملصق الفيلم/المسلسل في كل صفحات HA TV (البطاقات، الهيرو، صفحة التفاصيل).
/// لا تُنشئ أي صفحة نسخة خاصة بها من هذه الدوال.
library;

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

const List<String> _kPosterKeys = [
  'poster_hd', 'poster_url', 'posterUrl', 'poster', 'poster_image',
  'poster_path', 'posterPath', 'tmdb_poster_path', 'logo_url',
  'image_url', 'image', 'cover_url', 'cover_image', 'cover',
  'thumbnail_url', 'thumbnail', 'thumb',
];

const Set<String> _kTmdbKeys = {'poster_path', 'posterPath', 'tmdb_poster_path'};

/// يحوّل أي قيمة صورة إلى رابط مطلق صالح أو '' إن لم تكن صالحة.
String normalizeImageUrl(dynamic raw, {bool tmdbPath = false}) {
  if (raw == null) return '';
  var v = raw.toString().trim();
  if (v.isEmpty || v == 'null' || v == 'undefined') return '';
  if (v.startsWith('//')) v = 'https:$v';
  if (tmdbPath && v.startsWith('/')) v = 'https://image.tmdb.org/t/p/w500$v';
  if (!(v.startsWith('https://') || v.startsWith('http://'))) return '';
  // مسافات/حروف غير ASCII في الرابط تُفشل بعض العملاء.
  if (v.contains(' ') || v.runes.any((r) => r > 127)) {
    try {
      v = Uri.encodeFull(v);
    } catch (_) {}
  }
  return v;
}

/// ملصقات أُكِّدت في صفحة التفاصيل: تستعملها البطاقات لاحقاً فيظهر الملصق نفسه في كل مكان.
class VodPosterRegistry {
  VodPosterRegistry._();
  static final Map<String, String> _byKey = <String, String>{};

  static Iterable<String> _keys(Map<String, dynamic> item) sync* {
    final id = '${item['id'] ?? ''}'.trim();
    if (id.isNotEmpty) yield 'id:$id';
    final refs = item['_source_refs'];
    if (refs is List) {
      for (final r in refs) {
        if (r is Map && '${r['id'] ?? ''}'.isNotEmpty) yield 'id:${r['id']}';
      }
    }
    final tmdb = '${item['tmdb_id'] ?? item['tmdbId'] ?? ''}'.trim();
    if (tmdb.isNotEmpty && tmdb != 'null') yield 'tmdb:${item['kind'] ?? 'movie'}:$tmdb';
  }

  static String? lookup(Map<String, dynamic> item) {
    for (final k in _keys(item)) {
      final v = _byKey[k];
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  static void remember(Map<String, dynamic> item, String url) {
    if (url.isEmpty) return;
    if (_byKey.length > 3000) _byKey.remove(_byKey.keys.first);
    var changed = false;
    for (final k in _keys(item)) {
      if (_byKey[k] != url) changed = true;
      _byKey[k] = url;
    }
    if (changed) _scheduleSave();
  }

  // ---- حفظ الملصقات على القرص: تظهر فوراً عند فتح التطبيق دون أي طلب شبكة ----
  static const String _prefKey = 'poster_registry_v1';
  static Timer? _saveTimer;

  /// تُستدعى مرة عند بدء التطبيق (قبل runApp).
  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_prefKey);
      if (raw == null || raw.isEmpty) return;
      final m = jsonDecode(raw);
      if (m is Map) {
        for (final e in m.entries) {
          final v = '${e.value}';
          if (v.isNotEmpty) _byKey['${e.key}'] = v;
        }
      }
    } catch (_) {}
  }

  static void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), () async {
      try {
        final p = await SharedPreferences.getInstance();
        await p.setString(_prefKey, jsonEncode(_byKey));
      } catch (_) {}
    });
  }
}

/// كل الروابط المرشّحة للملصق بالترتيب (الأفضل أولاً، بلا تكرار).
/// تشمل: ما أكّدته صفحة التفاصيل، ثم حقول العنصر، ثم بدائل المصادر الأخرى المدموجة.
List<String> getVodPosterCandidates(Map<String, dynamic> item) {
  final out = <String>[];
  void add(String u) {
    if (u.isNotEmpty && !out.contains(u)) out.add(u);
  }

  final remembered = VodPosterRegistry.lookup(item);
  if (remembered != null) add(remembered);
  for (final key in _kPosterKeys) {
    add(normalizeImageUrl(item[key], tmdbPath: _kTmdbKeys.contains(key)));
  }
  final alts = item['_poster_alts'];
  if (alts is List) {
    for (final a in alts) {
      add(normalizeImageUrl(a));
    }
  }
  // الخلفية آخر خيار فقط (لا تُعرض كملصق إن وُجد غيرها).
  for (final key in const ['backdrop_hd', 'backdrop_url', 'backdrop']) {
    add(normalizeImageUrl(item[key]));
  }
  return out;
}

/// الملصق الأساسي للعنصر، أو '' إن لم يوجد.
String getVodPoster(Map<String, dynamic> item) {
  final c = getVodPosterCandidates(item);
  return c.isEmpty ? '' : c.first;
}

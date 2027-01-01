// lib/sources/src_net.dart — أدوات الشبكة المشتركة لمصادر المحتوى (داخلية، لا تظهر في الواجهة).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// أخطاء المصادر لا تُعرض للمستخدم أبداً؛ تُطبع في وضع التطوير فقط.
void srcLog(String tag, Object e) {
  if (kDebugMode) debugPrint('[src:$tag] $e');
}

/// إعداد المصادر القادم من السيرفر (/app-config → data.sources). عند غيابه تبقى القيم الافتراضية.
/// مثال: {"a": {"enabled": false}, "c": {"base": "https://new-host.example/"}} — العناوين https فقط.
class SourceConfig {
  static final Set<String> _off = <String>{};
  static final Map<String, String> _base = <String, String>{};
  static int revision = 0;
  static String _signature = '';

  static void apply(dynamic sources) {
    final signature = jsonEncode(sources ?? const <String, dynamic>{});
    if (signature != _signature) {
      _signature = signature;
      revision++;
    }
    _off.clear();
    _base.clear();
    if (sources is! Map) return;
    sources.forEach((k, v) {
      if (v is! Map) return;
      final key = '$k';
      if (v['enabled'] == false || '${v['enabled']}' == 'false') _off.add(key);
      final b = '${v['base'] ?? ''}'.trim();
      final u = Uri.tryParse(b);
      if (u != null && u.scheme == 'https' && u.host.isNotEmpty) _base[key] = b.endsWith('/') ? b : '$b/';
    });
  }

  static bool on(String key) => !_off.contains(key);

  /// عنوان أساسي بديل (https فقط) أو null للافتراضي.
  static String? base(String key) => _base[key];

  /// المضيف فقط (للمصدر الذي يُبنى عنوانه من اسم المضيف).
  static String? host(String key) => _base[key] == null ? null : Uri.parse(_base[key]!).host;
}

class _Hit {
  final int until;
  final String body;
  _Hit(this.until, this.body);
}

class SrcNet {
  static final http.Client _c = http.Client();
  static const String _ua =
      'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36';

  // كاش في الذاكرة + دمج الطلبات المتطابقة الجارية: نفس الرابط لا يُجلب مرتين خلال 5 دقائق.
  static final Map<String, _Hit> _cache = <String, _Hit>{};
  static final Map<String, Future<String>> _inflight = <String, Future<String>>{};

  /// طلب GET مع كاش. المهلة 10 ثوانٍ (كانت 20 × محاولتين = 40 ثانية لمصدر ميت).
  static Future<String> get(
    Uri uri, {
    Duration timeout = const Duration(seconds: 10),
    Duration ttl = const Duration(minutes: 5),
    bool fresh = false,
  }) {
    final key = uri.toString();
    if (!fresh) {
      final h = _cache[key];
      if (h != null && h.until > DateTime.now().millisecondsSinceEpoch) return Future<String>.value(h.body);
      final f = _inflight[key];
      if (f != null) return f;
    }
    return _inflight[key] = _load(key, uri, timeout, ttl);
  }

  static Future<String> _load(String key, Uri uri, Duration timeout, Duration ttl) async {
    try {
      final body = await _fetch(uri, timeout);
      if (_cache.length >= 80) _cache.remove(_cache.keys.first);
      _cache[key] = _Hit(DateTime.now().millisecondsSinceEpoch + ttl.inMilliseconds, body);
      return body;
    } finally {
      _inflight.remove(key);
    }
  }

  /// إعادة محاولة واحدة عند 5xx أو انقطاع عابر؛ المهلة لا تُعاد.
  static Future<String> _fetch(Uri uri, Duration timeout) async {
    Object? last;
    for (var i = 0; i < 2; i++) {
      try {
        final res = await _c.get(uri, headers: {'User-Agent': _ua, 'Accept': '*/*'}).timeout(timeout);
        if (res.statusCode >= 500 && i == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 400));
          continue;
        }
        if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
        return utf8.decode(res.bodyBytes, allowMalformed: true);
      } on TimeoutException {
        rethrow;
      } on SocketException catch (e) {
        last = e;
      } on http.ClientException catch (e) {
        last = e;
      }
    }
    throw last ?? const HttpException('failed');
  }

  /// يمسح الكاش (سحب للتحديث).
  static void clear() => _cache.clear();

  static dynamic _decode(String s) => jsonDecode(s);

  /// فك JSON: الاستجابات الكبيرة تُفكّ في isolate حتى لا تتجمّد الواجهة.
  static Future<dynamic> json(Uri uri, {Duration timeout = const Duration(seconds: 10)}) async {
    final body = await get(uri, timeout: timeout);
    return body.length > 20000 ? compute(_decode, body) : jsonDecode(body);
  }
}

/// أول قيمة نصية غير فارغة من المفاتيح المعطاة.
String txt(Map? o, List<String> keys) {
  if (o == null) return '';
  for (final k in keys) {
    final v = o[k];
    if (v == null || v is Map || v is List) continue;
    final s = v.toString().trim();
    if (s.isNotEmpty && s != 'null') return s;
  }
  return '';
}

/// تقييم من 0 إلى 10 بخانة عشرية واحدة، أو null.
double? parseRating(Map o) {
  for (final k in const ['stars', 'rate', 'imdbRate', 'imdb_rate', 'imdbRating', 'rating', 'tmdbRate']) {
    final v = double.tryParse(txt(o, [k]).replaceAll(',', '.'));
    if (v == null) continue;
    final s = v > 10 ? v / 10 : v;
    if (s > 0 && s <= 10) return double.parse(s.toStringAsFixed(1));
  }
  return null;
}

final RegExp _tagPrefix = RegExp(r'^\s*(?:EAR|SHAM|KH|WIT|SH|AR|EN|TR|HI|KR|FR|NF)\s*[|:\-–—]\s+', caseSensitive: false);

/// يحذف بادئات الوسوم التي تأتي من المصادر («EAR - » …) من اسم العمل. لإضافة وسم جديد أضفه للقائمة أعلاه.
String cleanTitle(String s) => s.replaceFirst(_tagPrefix, '').trim();

String normTitle(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

/// عنصر بنفس شكل عناصر السيرفر التي تقرؤها صفحات التطبيق.
Map<String, dynamic> mkItem({
  required String id,
  required String name,
  required String kind, // movie | series | episode
  String logo = '',
  String backdrop = '',
  String plot = '',
  String year = '',
  double? rating,
  String lang = '',
  int? season,
  int? episode,
  String seriesId = '',
  String seriesName = '',
  String tmdbId = '',
}) {
  final y = int.tryParse(RegExp(r'\d{4}').firstMatch(year)?.group(0) ?? '');
  return <String, dynamic>{
    'id': id,
    'name': name,
    'kind': kind,
    'logo_url': logo,
    'backdrop_url': backdrop.isEmpty ? logo : backdrop,
    'plot': plot,
    'category': '',
    if (y != null && y > 1800) 'year': y,
    if (rating != null) 'rating': rating,
    if (lang.isNotEmpty) 'lang': lang,
    if (season != null) 'season': season,
    if (episode != null) 'episode_num': episode,
    if (seriesId.isNotEmpty) 'series_row_id': seriesId,
    if (seriesName.isNotEmpty) 'series_name': seriesName,
    if (RegExp(r'^[1-9]\d*$').hasMatch(tmdbId.trim())) 'tmdb_id': tmdbId.trim(),
    '_ext': true, // عنصر من مصدر خارجي: رابط التشغيل يُحلّ عند الطلب
  };
}

/// يختار أنسب جودة للهاتف: الأعلى حتى 1080، وإلا الأول.
String? pickBestUrl(List<Map<String, String>> streams) {
  if (streams.isEmpty) return null;
  int h(Map<String, String> s) => int.tryParse(RegExp(r'\d+').firstMatch(s['quality'] ?? '')?.group(0) ?? '') ?? 0;
  final ok = streams.where((s) => h(s) > 0 && h(s) <= 1080).toList()..sort((a, b) => h(b).compareTo(h(a)));
  return (ok.isNotEmpty ? ok.first : streams.first)['url'];
}

// ha_service.dart — الاتصال بسيرفر HA TV (تطبيق الهاتف).
// الحزم: flutter pub add http flutter_secure_storage device_info_plus android_id package_info_plus
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:android_id/android_id.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import 'disk_cache.dart';
import 'sources/src_net.dart' show SourceConfig, cleanTitle;
import 'sources/vod_sources.dart';
import 'url_scrub.dart';
import 'l10n.dart';

/// نتيجة التحقق من كود التفعيل (تستعملها صفحة التفعيل).
class VerifyResult {
  const VerifyResult(this.ok, this.message);
  final bool ok;
  final String message;
}

class HaConfig {
  const HaConfig({
    this.maintenance = false,
    this.maintenanceMessage = '',
    this.welcomeMessage = '',
    this.minVersion = '',
    this.latestVersion = '',
    this.updateUrl = '',
    this.updateNotes = '',
    this.secMode = 'report',
    this.secBlockVpn = false,
    this.secCertSha256 = '',
    this.requireCode = true,
  });
  final bool maintenance;
  final String maintenanceMessage;
  final String welcomeMessage;
  final String minVersion;
  final String latestVersion; // آخر إصدار متاح (تحديث اختياري)
  final String updateUrl;
  final String updateNotes;
  final String secMode; // off | report | block
  final bool secBlockVpn;
  final String secCertSha256; // بصمة توقيع التطبيق الصحيح (فارغ = لا تحقق)
  final bool requireCode; // false = يفتح التطبيق بلا كود تفعيل (وضع مفتوح من لوحة التحكم)
}

class HaException implements Exception {
  const HaException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// ترفض الخادم التذكرة (كود محظور/منتهٍ/جهاز آخر): يعود التطبيق لصفحة الكود تلقائياً.
class SessionExpired implements Exception {
  const SessionExpired(this.message);
  final String message;
  @override
  String toString() => message;
}

class HaService {
  HaService._();

  static const baseUrl = String.fromEnvironment(
    'HA_API_BASE_URL',
    defaultValue: 'https://ha-tv-server.onrender.com',
  );
  static const deviceType = 'phone';
  static const MethodChannel _nativeYacineChannel = MethodChannel('com.hatv/security');

  static const _storage = FlutterSecureStorage();
  static const _timeout = Duration(seconds: 40); // الخطة المجانية: السيرفر قد يحتاج ~30 ثانية ليستيقظ

  /// يضبط عند انتهاء الجلسة؛ يستمع إليه main.dart ويفتح صفحة الكود.
  static final ValueNotifier<String?> sessionExpired = ValueNotifier<String?>(null);

  static List<Map<String, dynamic>>? _channels;

  /// وضع مفتوح: السيرفر قال require_code=false، فلا نرسل تذكرة ولا نُخرج المستخدم عند رفضها.
  static bool openMode = false;

  // ---------------- الجلسة ----------------
  static Future<bool> hasSession() async => (await _storage.read(key: 'token'))?.isNotEmpty ?? false;

  static Future<void> _clearSession() async {
    await _storage.delete(key: 'token');
    await _storage.delete(key: 'expires_at');
    await _storage.delete(key: 'code');
    _channels = null;
    await DiskCache.clear(); // قوائم الأفلام المحفوظة تخص الاشتراك
  }

  static Future<void> logout() => _clearSession();

  static Future<DateTime?> expiresAt() async {
    final s = await _storage.read(key: 'expires_at');
    if (s == null || s.isEmpty) return null;
    return DateTime.tryParse(s)?.toLocal();
  }

  /// عدد الأيام المتبقية (null إن لم يُعرف).
  static Future<int?> daysLeft() async {
    final d = await expiresAt();
    if (d == null) return null;
    return (d.difference(DateTime.now()).inHours / 24).ceil();
  }

  static Future<String> maskedCode() async {
    final c = await _storage.read(key: 'code') ?? '';
    if (c.length < 6) return c;
    return '${c.substring(0, 5)}••••${c.substring(c.length - 4)}';
  }

  // ---------------- معلومات الجهاز ----------------
  static Future<String> deviceId() async {
    final saved = await _storage.read(key: 'device_id');
    if (saved != null && saved.isNotEmpty) return saved;
    String? id;
    try {
      if (Platform.isAndroid) {
        id = await const AndroidId().getId();
      } else if (Platform.isIOS) {
        id = (await DeviceInfoPlugin().iosInfo).identifierForVendor;
      }
    } catch (_) {}
    if (id == null || id.isEmpty) {
      final r = Random.secure();
      id = List<String>.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    }
    await _storage.write(key: 'device_id', value: id);
    return id;
  }

  static Future<String> deviceName() async {
    try {
      final p = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final a = await p.androidInfo;
        return '${a.manufacturer} ${a.model}'.trim();
      }
      if (Platform.isIOS) return (await p.iosInfo).name;
    } catch (_) {}
    return 'Unknown device';
  }

  static Future<String> appVersion() async => (await PackageInfo.fromPlatform()).version;

  static bool isOlder(String current, String min) {
    if (min.trim().isEmpty) return false;
    List<int> parse(String v) =>
        v.split('.').map((x) => int.tryParse(x.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
    final a = parse(current), b = parse(min);
    for (var i = 0; i < 3; i++) {
      final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
      if (x != y) return x < y;
    }
    return false;
  }

  // ---------------- الطلبات ----------------
  static Future<Map<String, dynamic>> _send(String method, String path,
      {Map<String, dynamic>? body, bool auth = true}) async {
    final uri = Uri.parse('$baseUrl$path');
    final headers = <String, String>{'Content-Type': 'application/json; charset=utf-8'};
    if (auth && !openMode) {
      final t = await _storage.read(key: 'token');
      if (t != null && t.isNotEmpty) headers['Authorization'] = 'Bearer $t';
    }
    final attempts = method == 'GET' ? 2 : 1; // إعادة المحاولة لطلبات القراءة فقط
    for (var i = 0; i < attempts; i++) {
      try {
        final res = method == 'POST'
            ? await http.post(uri, headers: headers, body: jsonEncode(body ?? <String, dynamic>{})).timeout(_timeout)
            : await http.get(uri, headers: headers).timeout(_timeout);
        var json = <String, dynamic>{};
        try {
          final d = jsonDecode(utf8.decode(res.bodyBytes));
          if (d is Map) json = Map<String, dynamic>.from(d);
        } catch (_) {}
        if (auth && openMode && (res.statusCode == 401 || res.statusCode == 403)) {
          // السيرفر ما زال يطلب كوداً رغم الوضع المفتوح (إعداد غير متسق): لا نحلقة تفعيل، رسالة واضحة فقط
          throw  HaException(tr('الخدمة تتطلب كود تفعيل حالياً. أعد فتح التطبيق بعد قليل.'));
        }
        if (auth && (res.statusCode == 401 || res.statusCode == 403)) {
          final msg = (json['message'] ?? tr('انتهت الجلسة، أدخل كود التفعيل من جديد')).toString();
          await _clearSession();
          sessionExpired.value = msg;
          throw SessionExpired(msg);
        }
        if (json.isEmpty && res.statusCode >= 400) {
          throw HaException(trp('خطأ في السيرفر ({c})', {'c': res.statusCode}));
        }
        return json;
      } on TimeoutException {
        if (i == attempts - 1) throw  HaException(tr('السيرفر لا يستجيب، حاول بعد قليل'));
      } on SocketException {
        if (i == attempts - 1) throw  HaException(tr('لا يوجد اتصال بالإنترنت'));
      } on http.ClientException {
        if (i == attempts - 1) throw  HaException(tr('تعذّر الاتصال بالسيرفر'));
      }
    }
    throw  HaException(tr('تعذّر الاتصال بالسيرفر'));
  }

  static Future<List<Map<String, dynamic>>> _list(String path) async {
    final j = await _send('GET', path);
    if (j['success'] != true) throw HaException((j['message'] ?? tr('تعذّر تحميل البيانات')).toString());
    final d = j['data'];
    if (d is! List) return <Map<String, dynamic>>[];
    return d.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  // ---------------- التفعيل ----------------
  static Future<Map<String, dynamic>> _verifyRaw(String code) async => _send('POST', '/verify-code', auth: false, body: {
    'code': code.trim(),
    'device_id': await deviceId(),
    'device_name': await deviceName(),
    'device_type': deviceType,
  });

  static Future<void> _saveSession(String code, Map<String, dynamic> j) async {
    await _storage.write(key: 'token', value: j['token'].toString());
    await _storage.write(key: 'code', value: code.trim());
    final d = j['data'];
    if (d is Map) await _storage.write(key: 'expires_at', value: '${d['expires_at'] ?? ''}');
  }

  static Future<VerifyResult> verify(String code) async {
    try {
      final j = await _verifyRaw(code);
      if (j['success'] == true && j['token'] != null) {
        await _saveSession(code, j);
        _channels = null;
        return  VerifyResult(true, tr('تم التفعيل'));
      }
      return VerifyResult(false, (j['message'] ?? tr('تعذّر التفعيل')).toString());
    } on HaException catch (e) {
      return VerifyResult(false, e.message);
    } catch (_) {
      return  VerifyResult(false, tr('تعذّر الاتصال بالسيرفر'));
    }
  }

  /// يجدّد التذكرة وتاريخ الانتهاء عند كل تشغيل (يلتقط التمديد من اللوحة).
  /// يرجع null إن استمرت الجلسة، أو رسالة السبب إن انتهت.
  static Future<String?> refreshSession() async {
    final code = await _storage.read(key: 'code');
    if (code == null || code.isEmpty) return null; // لا نملك الكود: نكمل بالتذكرة الحالية
    try {
      final j = await _verifyRaw(code);
      if (j['success'] == true && j['token'] != null) {
        await _saveSession(code, j);
        return null;
      }
      await _clearSession();
      return (j['message'] ?? tr('انتهت صلاحية الكود، أدخل كوداً جديداً')).toString();
    } catch (_) {
      return null; // مشكلة اتصال: لا نُخرج المستخدم
    }
  }

  // ---------------- المحتوى ----------------
  static Future<List<Map<String, dynamic>>> channels({bool force = false}) async {
    if (!force && _channels != null) return _channels!;
    final list = await _list('/channels');
    _channels = list;
    return list;
  }

  static Future<List<Map<String, dynamic>>> categories() => _list('/categories');
  static Future<List<Map<String, dynamic>>> matches() => _list('/matches');
  static Future<List<Map<String, dynamic>>> notifications() => _list('/notifications');

  /// سحب للتحديث: يمسح كاش الذاكرة للأفلام والمصادر.
  static void clearVodCache() {
    _vodCache.clear();
    _rowsCache.clear();
    VodSources.clearCache();
  }

  /// ينظّف أسماء الأعمال من وسوم المصادر (يعدّل العناصر في مكانها).
  static List<dynamic> _tidy(List<dynamic> items) {
    for (final m in items) {
      if (m is Map && m['name'] is String) {
        final n = cleanTitle(m['name'] as String);
        if (n.isNotEmpty) m['name'] = n;
      }
    }
    return items;
  }

  static final Map<String, List<Object>> _vodCache = <String, List<Object>>{}; // مفتاح -> [انتهاء، النتيجة]

  /// الأفلام والمسلسلات مع كاش 3 دقائق (البحث لا يُخزَّن): التنقل بين الصفحات والعودة إليها فوري.
  static Future<Map<String, dynamic>> vod({
    String kind = '',
    String cat = '',
    String q = '',
    int page = 1,
    int limit = 60,
    String sort = 'new',
    int year = 0,
    String lang = '',
    double minRating = 0,
    String genre = '',
  }) async {
    final key = '$kind|$cat|$page|$limit|$sort|$year|$lang|$minRating|$genre';
    final now = DateTime.now().millisecondsSinceEpoch;
    if (q.trim().isEmpty) {
      final hit = _vodCache[key];
      if (hit != null && (hit[0] as int) > now) return hit[1] as Map<String, dynamic>;
    }
    final r = await _vodFetch(kind: kind, cat: cat, q: q, page: page, limit: limit, sort: sort, year: year, lang: lang, minRating: minRating, genre: genre);
    // لا نحفظ النتيجة الفارغة، وإلا أعاد زر «إعادة المحاولة» نفس الفراغ لمدة 3 دقائق
    if (q.trim().isEmpty && r['success'] == true && r['data'] is List && (r['data'] as List).isNotEmpty) {
      if (_vodCache.length >= 40) _vodCache.remove(_vodCache.keys.first);
      _vodCache[key] = <Object>[now + 180000, r];
    }
    return r;
  }

  /// نتائج السيرفر + مصادر المحتوى الخارجية (تُدمج بصمت وبنفس الشكل).
  static Future<Map<String, dynamic>> _vodFetch({
    String kind = '',
    String cat = '',
    String q = '',
    int page = 1,
    int limit = 60,
    String sort = 'new',
    int year = 0,
    String lang = '',
    double minRating = 0,
    String genre = '',
  }) async {
    final srv = _vodServer(kind: kind, cat: cat, q: q, page: page, limit: limit, sort: sort, year: year, lang: lang, minRating: minRating, genre: genre);
    if (sort == 'views') {
      final r = await srv; // عدّاد المشاهدات عند السيرفر فقط
      _tidy(r['data'] is List ? r['data'] as List : const []);
      return r;
    }
    final extraF = VodSources.catalog(kind: kind, q: q, page: page, cat: cat); // يعمل بالتوازي مع السيرفر
    Map<String, dynamic>? j;
    Object? err;
    try {
      j = await srv;
    } on SessionExpired {
      rethrow;
    } catch (e) {
      err = e;
    }
    var extra = await extraF;
    if (year > 0) extra = extra.where((m) => m['year'] == year).toList();
    if (minRating > 0) extra = extra.where((m) => m['rating'] is num && (m['rating'] as num) >= minRating).toList();
    if (lang.isNotEmpty || genre.isNotEmpty) extra = <Map<String, dynamic>>[]; // لا بيانات لغة/نوع لهذه العناصر
    final base = j ?? <String, dynamic>{};
    final serverOk = base['success'] == true;
    if (!serverOk && extra.isEmpty) {
      if (err != null) throw err;
      return base;
    }
    final serverData = serverOk && base['data'] is List ? base['data'] as List : const [];
    final serverTotal = serverOk ? ((base['total'] as num?)?.toInt() ?? serverData.length) : 0;
    var merged = <dynamic>[...serverData, ...extra];
    // احتياط: إن لم يرجع السيرفر ولا المصادر شيئاً، نعرض محتوى صفوف الرئيسية
    final noFilters = q.isEmpty && cat.isEmpty && year == 0 && lang.isEmpty && minRating == 0 && genre.isEmpty;
    if (merged.isEmpty && page == 1 && noFilters && kind.isNotEmpty) {
      try {
        final rows = await VodSources.rows(kind: kind, per: 30);
        merged = <dynamic>[
          for (final row in rows)
            if (row['items'] is List) ...(row['items'] as List),
        ];
      } catch (_) {}
    }
    return <String, dynamic>{
      ...base,
      'success': true,
      'data': _tidy(VodSources.dedupe(merged)),
      'total': serverTotal,
      // هل توجد صفحة أخرى؟ إما عند السيرفر، أو لأن المصادر الخارجية ما زالت تُرجع نتائج
      'has_more': extra.isNotEmpty || (serverOk && page * limit < serverTotal),
    };
  }

  /// الأفلام والمسلسلات (مسار /vod): kind = movie | series، مع بحث وفلترة وترتيب وصفحات.
  static Future<Map<String, dynamic>> _vodServer({
    String kind = '',
    String cat = '',
    String q = '',
    int page = 1,
    int limit = 60,
    String sort = 'new', // new | name | views | rating
    int year = 0,
    String lang = '',
    double minRating = 0,
    String genre = '',
  }) =>
      _send('GET',
          '/vod?kind=$kind&cat=${Uri.encodeQueryComponent(cat)}&q=${Uri.encodeQueryComponent(q)}&page=$page&limit=$limit&sort=$sort&year=$year&lang=$lang&min_rating=$minRating&genre=${Uri.encodeQueryComponent(genre)}');

  /// أول عناصر كل باقة (للصفوف في تبويبي الأفلام والمسلسلات): rows = [{category, count, items}].
  static Future<Map<String, dynamic>> _vodRowsServer({String kind = '', int per = 15}) => _send('GET', '/vod/rows?kind=$kind&per=$per');

  /// صفوف الباقات: صفوف السيرفر + صفوف مصادر المحتوى (تُدمج الصفوف المتطابقة العنوان).
  static final Map<String, List<Object>> _rowsCache = <String, List<Object>>{};

  static Future<Map<String, dynamic>> vodRows({String kind = '', int per = 15}) async {
    final key = '$kind|$per';
    final hit = _rowsCache[key];
    if (hit != null && (hit[0] as int) > DateTime.now().millisecondsSinceEpoch) return hit[1] as Map<String, dynamic>;
    final r = await _vodRowsFetch(kind: kind, per: per);
    if (r['rows'] is List && (r['rows'] as List).isNotEmpty) {
      _rowsCache[key] = <Object>[DateTime.now().millisecondsSinceEpoch + 180000, r];
    }
    return r;
  }

  static Future<Map<String, dynamic>> _vodRowsFetch({String kind = '', int per = 15}) async {
    final srv = _vodRowsServer(kind: kind, per: per);
    final extraF = kind.isEmpty ? Future<List<Map<String, dynamic>>>.value(<Map<String, dynamic>>[]) : VodSources.rows(kind: kind, per: per);
    Map<String, dynamic> j = <String, dynamic>{};
    try {
      j = await srv;
    } on SessionExpired {
      rethrow;
    } catch (_) {}
    final extra = await extraF;
    final rows = <dynamic>[if (j['rows'] is List) ...(j['rows'] as List)];
    for (final r in extra) {
      final i = rows.indexWhere((x) => x is Map && '${x['category']}' == '${r['category']}');
      if (i < 0) {
        rows.add(r);
        continue;
      }
      final row = rows[i] as Map;
      final items = <dynamic>[
        if (row['items'] is List) ...(row['items'] as List),
        ...(r['items'] as List),
      ];
      row['items'] = VodSources.dedupe(items);
      row['count'] = ((row['count'] as num?)?.toInt() ?? 0) + ((r['count'] as num?)?.toInt() ?? 0);
    }
    for (final r in rows) {
      if (r is Map && r['items'] is List) _tidy(r['items'] as List);
    }
    return <String, dynamic>{...j, 'rows': rows};
  }

  /// النوع يأتي من حقل kind المحفوظ في السيرفر (من مصدر البيانات)، ولا يُستنتج من اسم الباقة أبداً.
  static bool isVod(Map<String, dynamic> c) {
    final k = c['kind'];
    return k == 'movie' || k == 'series' || k == 'episode';
  }

  /// يسجّل مشاهدة فيلم أو مسلسل (للأكثر مشاهدة). لا يفعل شيئاً للبث المباشر ولا للحلقات.
  static void countView(Map<String, dynamic> c) {
    final k = c['kind'];
    if ((k != 'movie' && k != 'series') || c['id'] == null || VodSources.owns(c['id'])) return;
    _send('POST', '/vod/view', body: <String, dynamic>{'id': c['id']}).catchError((_) => <String, dynamic>{});
  }

  /// اقتراحات البحث أثناء الكتابة: {suggestions:[...]} وبدون نص {trending:[...]} (الأكثر مشاهدة).
  static Future<Map<String, dynamic>> vodSuggest({String q = '', String kind = ''}) =>
      _send('GET', '/vod/suggest?kind=$kind&q=${Uri.encodeQueryComponent(q)}');

  /// محتويات مشابهة لفيلم/مسلسل من مكتبتك: {items:[...]}.
  static Future<Map<String, dynamic>> vodSimilar(dynamic id, {int limit = 20}) async =>
      VodSources.owns(id) ? <String, dynamic>{'success': false} : await _send('GET', '/vod/$id/similar?limit=$limit');

  /// صفحة ممثل: {person:{name,photo,biography,...}, items:[أعماله الموجودة في مكتبتك], credits_total}.
  static Future<Map<String, dynamic>> vodPerson(dynamic personId) => _send('GET', '/vod/person/$personId');

  /// معلومات حلقات المواسم من TMDB: {seasons:{"1":{name, episodes:{"3":{title, overview, air_date, still, rating, runtime}}}}}.
  static Future<Map<String, dynamic>> seriesMeta(
    dynamic id,
    Iterable<dynamic> seasons, {
    String? externalTmdbId,
  }) async {
    final nums = seasons.map((e) => '$e').join(',');
    if (VodSources.owns(id)) {
      final tmdb = (externalTmdbId ?? '').trim();
      if (!RegExp(r'^[1-9]\d*$').hasMatch(tmdb)) {
        return <String, dynamic>{'success': false, 'seasons': <String, dynamic>{}};
      }
      return _send('GET', '/series/external/$tmdb/meta?s=${Uri.encodeQueryComponent(nums)}');
    }
    return _send('GET', '/series/$id/meta?s=${Uri.encodeQueryComponent(nums)}');
  }

  /// تفاصيل TMDB لمسلسل مصدره خارجي؛ لا يستبدل مسارات تفاصيل مكتبة HA TV القديمة.
  static Future<Map<String, dynamic>> platformSeries(String ids) => _send('GET', '/vod/platform?ids=$ids');

  static Future<Map<String, dynamic>> tmdbBatch(List<Map<String, dynamic>> items) =>
      _send('POST', '/vod/tmdb/batch', body: <String, dynamic>{'items': items});

  static Future<Map<String, dynamic>> externalSeriesDetails(String tmdbId, {bool movie = false}) async {
    final id = tmdbId.trim();
    if (!RegExp(r'^[1-9]\d*$').hasMatch(id)) return <String, dynamic>{'success': false};
    return _send('GET', '/vod/external/$id/details${movie ? '?type=movie' : ''}');
  }

  /// بحث عن ترجمات: {items:[{provider, lang, label, ref}], providers:[...]}.
  static Future<Map<String, dynamic>> subsSearch(dynamic id, {int season = 0, int episode = 0, String lang = 'ar,en'}) async =>
      VodSources.owns(id)
          ? <String, dynamic>{'success': true, 'items': <dynamic>[], 'note': tr('لا توجد ترجمة لهذا العمل باللغات المختارة')}
          : await _send('GET', '/subs/search?id=$id&season=$season&episode=$episode&lang=$lang');

  /// نص ترجمة SRT جاهز (UTF-8) من المصدر المختار.
  static Future<String> subsFile(String provider, String ref, String lang) async {
    final j = await _send('GET', '/subs/file?p=${Uri.encodeQueryComponent(provider)}&ref=${Uri.encodeQueryComponent(ref)}&lang=$lang');
    if (j['success'] != true) throw HaException('${j['message'] ?? tr('تعذّر تنزيل الترجمة')}');
    return '${j['srt'] ?? ''}';
  }

  /// مزامنة بين أجهزة الكود الواحد: {enabled, data}.
  static Future<Map<String, dynamic>> syncGet() => _send('GET', '/sync');
  static Future<Map<String, dynamic>> syncPut(Map<String, dynamic> data) => _send('POST', '/sync', body: <String, dynamic>{'data': data});

  /// تقرير تشخيص (يُرسل بصمت، لا يرمي أبداً).
  static Future<void> sendDiagnostic(Map<String, dynamic> body) async {
    try {
      await _send('POST', '/diagnostics', body: body);
    } catch (_) {}
  }

  /// تفاصيل فيلم/مسلسل: {cast, directors, trailers, tagline, vote_average, vote_count, certification, sources:[{label,url}]}.
  static Future<Map<String, dynamic>> vodDetails(dynamic id) async =>
      VodSources.owns(id) ? <String, dynamic>{'success': false} : await _send('GET', '/vod/$id/details');

  /// مواسم وحلقات مسلسل (يجلبها السيرفر من المزوّد عند أول طلب): {series, seasons:[{season, episodes:[...]}]}.
  static Future<Map<String, dynamic>> seriesEpisodes(dynamic id) async =>
      id is Map
          ? await VodSources.episodesFor(Map<String, dynamic>.from(id))
          : (VodSources.owns(id) ? await VodSources.episodes(id) : await _send('GET', '/series/$id/episodes'));

  static Future<HaConfig> appConfig() async {
    try {
      final j = await _send('GET', '/app-config', auth: false);
      final d = j['data'];
      if (d is! Map) return const HaConfig();
      SourceConfig.apply(d['sources']); // تفعيل/تعطيل/تبديل عناوين مصادر المحتوى من السيرفر
      final needCode = !(d['require_code'] == false || '${d['require_code']}' == 'false' || '${d['require_code']}' == '0');
      openMode = !needCode;
      return HaConfig(
        maintenance: d['maintenance'] == true,
        maintenanceMessage: '${d['maintenance_message'] ?? ''}',
        welcomeMessage: '${d['welcome_message'] ?? ''}',
        minVersion: '${d['min_version'] ?? ''}',
        latestVersion: '${d['latest_version'] ?? ''}',
        updateUrl: '${d['update_url'] ?? ''}',
        updateNotes: '${d['update_notes'] ?? ''}',
        secMode: const ['off', 'report', 'block'].contains('${d['sec_mode']}') ? '${d['sec_mode']}' : 'report',
        secBlockVpn: d['sec_block_vpn'] == true || '${d['sec_block_vpn']}' == 'true',
        secCertSha256: '${d['sec_cert_sha256'] ?? ''}',
        requireCode: needCode,
      );
    } catch (_) {
      return const HaConfig(); // عند الفشل لا نمنع المستخدم
    }
  }


  /// مصادر البث الحي التي لا تخزّن رابطاً مباشراً في جدول القنوات.
  static bool isDramaLive(Map<String, dynamic> c) =>
      '${c['source_type'] ?? ''}'.trim().toLowerCase() == 'dramalive';

  static bool isVavoo(Map<String, dynamic> c) =>
      '${c['source_type'] ?? ''}'.trim().toLowerCase() == 'vavoo';

  static bool isGenral(Map<String, dynamic> c) =>
      '${c['source_type'] ?? ''}'.trim().toLowerCase() == 'genral';

  /// Yacine يخزّن معرّف القناة بصيغة yacine:// ولا يملك رابط بث ثابتاً.
  /// يحلّ الهاتف الرابط مباشرة بمحرك Yacine الأصلي، بينما تبقى إدارة القناة في Backend.
  static bool isYacine(Map<String, dynamic> c) =>
      '${c['source_type'] ?? ''}'.trim().toLowerCase() == 'yacine' ||
      '${c['primary_url'] ?? ''}'.trim().toLowerCase().startsWith('yacine://');

  static bool isProviderLive(Map<String, dynamic> c) =>
      isDramaLive(c) || isVavoo(c) || isGenral(c) || isYacine(c);

  /// يختار جهة حلّ البث حسب المصدر: Yacine مباشرة من الهاتف، وبقية المصادر من Backend.
  /// تبقى قائمة القنوات والتصنيفات وحالة التفعيل دائماً تحت تحكم Backend.
  static Future<Map<String, dynamic>> resolveProviderLiveSource(Map<String, dynamic> channel) {
    if (isYacine(channel)) return resolveYacineSource(channel);
    return resolveLiveSource(channel['id']);
  }

  /// يستخرج رابط Yacine من الهاتف باستخدام محرك JVM الأصلي المرفق بالتطبيق.
  /// مصدر القناة ومعرّفها وحالتها ما زالت تأتي من سجل القناة الذي يديره Backend.
  static Future<Map<String, dynamic>> resolveYacineSource(Map<String, dynamic> channel) async {
    final stored = '${channel['primary_url'] ?? channel['active_url'] ?? ''}'.trim();
    var sourceId = stored;
    if (sourceId.toLowerCase().startsWith('yacine://')) {
      sourceId = sourceId.substring('yacine://'.length);
    }
    if (sourceId.isEmpty || sourceId == 'null') {
      sourceId = '${channel['source_id'] ?? channel['yacine_id'] ?? ''}'.trim();
    }
    if (sourceId.isEmpty || sourceId == 'null') {
      throw const HaException('معرّف قناة Yacine غير موجود في بيانات Backend');
    }

    // على Android يعمل المحرك الأصلي محلياً لتجاوز قيود اتصال Render بخوادم Playback.
    if (!Platform.isAndroid) return resolveLiveSource(channel['id']);
    try {
      final raw = await _nativeYacineChannel.invokeMethod<String>(
        'resolveYacine',
        <String, dynamic>{'id': sourceId},
      );
      if (raw == null || raw.isEmpty) throw const HaException('محرك Yacine لم يرجع نتيجة');
      final decoded = jsonDecode(raw);
      if (decoded is! Map) throw const HaException('استجابة محرك Yacine غير صالحة');
      final data = Map<String, dynamic>.from(decoded);
      final url = '${data['url'] ?? ''}'.trim();
      if (!url.startsWith('http://') && !url.startsWith('https://')) {
        throw const HaException('محرك Yacine لم يرجع رابط بث صالحاً');
      }
      final headers = <String, String>{};
      if (data['headers'] is Map) {
        (data['headers'] as Map).forEach((key, value) {
          if (key != null && value != null && '$key'.trim().isNotEmpty && '$value'.trim().isNotEmpty) {
            headers['$key'] = '$value';
          }
        });
      }
      final alternatives = <String>[];
      if (data['alternatives'] is List) {
        for (final item in data['alternatives'] as List) {
          final candidate = '${item ?? ''}'.trim();
          if ((candidate.startsWith('http://') || candidate.startsWith('https://')) &&
              candidate != url && !alternatives.contains(candidate)) alternatives.add(candidate);
        }
      }
      return <String, dynamic>{
        'url': url,
        'alternatives': alternatives,
        'headers': headers,
        'data': data,
        'source_type': 'yacine',
        'resolved_on_device': true,
      };
    } on PlatformException catch (e) {
      throw HaException('Yacine: ${e.message ?? e.code}');
    } on MissingPluginException {
      throw const HaException('محرك Yacine الأصلي غير موجود في هذه النسخة من التطبيق');
    }
  }

  /// يطلب رابط بث حي متجدداً من Backend للمصادر التي ما زالت تُحلّ على السيرفر.
  static Future<Map<String, dynamic>> resolveLiveSource(dynamic channelId) async {
    final id = '${channelId ?? ''}'.trim();
    if (id.isEmpty || id == 'null') {
      throw const HaException('معرّف القناة غير موجود لطلب رابط البث');
    }
    final j = await _send('GET', '/stream/resolve/${Uri.encodeComponent(id)}');
    if (j['success'] != true) {
      throw HaException('${j['message'] ?? 'تعذّر استخراج رابط البث من المصدر'}');
    }
    final raw = j['data'];
    if (raw is! Map) {
      throw const HaException('استجابة رابط البث غير صالحة من السيرفر');
    }
    final data = Map<String, dynamic>.from(raw);
    String url = '';
    for (final key in const ['url', 'stream_url']) {
      final value = '${data[key] ?? ''}'.trim();
      if (value.startsWith('http://') || value.startsWith('https://')) {
        url = value;
        break;
      }
    }
    if (url.isEmpty) {
      throw const HaException('السيرفر لم يرجع رابط بث صالحاً');
    }

    final headers = <String, String>{};
    final rawHeaders = data['headers'];
    if (rawHeaders is Map) {
      rawHeaders.forEach((key, value) {
        final k = '$key'.trim();
        final v = '$value'.trim();
        if (k.isNotEmpty && v.isNotEmpty && value != null) headers[k] = v;
      });
    }
    final ua = '${data['user_agent'] ?? data['userAgent'] ?? ''}'.trim();
    final referer = '${data['referer'] ?? data['referrer'] ?? ''}'.trim();
    if (ua.isNotEmpty) headers.putIfAbsent('User-Agent', () => ua);
    if (referer.isNotEmpty) headers.putIfAbsent('Referer', () => referer);

    final alternatives = <String>[];
    final rawAlternatives = data['alternatives'];
    if (rawAlternatives is List) {
      for (final item in rawAlternatives) {
        final candidate = '${item ?? ''}'.trim();
        if ((candidate.startsWith('http://') || candidate.startsWith('https://')) &&
            candidate != url && !alternatives.contains(candidate)) {
          alternatives.add(candidate);
        }
      }
    }
    return <String, dynamic>{'url': url, 'alternatives': alternatives, 'headers': headers, 'data': data};
  }

  /// توافق رجعي مع الاستدعاءات القديمة الخاصة بـ DramaLive.
  static Future<Map<String, dynamic>> resolveDramaLive(dynamic channelId) =>
      resolveLiveSource(channelId);

  /// روابط القناة بترتيب المحاولة: الفعّال ثم الأساسي ثم الاحتياطيات.
  static List<String> urlsOf(Map<String, dynamic> c) {
    final seen = <String>{};
    final out = <String>[];
    for (final k in const ['active_url', 'primary_url', 'alt_url_1', 'alt_url_2', 'alt_url_3']) {
      final u = '${c[k] ?? ''}'.trim();
      if (u.isNotEmpty && seen.add(u)) out.add(u);
    }
    return out;
  }

  /// عمل محفوظ محلياً (تابع المشاهدة/المفضلة) لا يحمل رابط بثّ لأننا لا نخزّن الروابط.
  /// يجلبه من مصدره: مصدر خارجي ← السيرفر (قائمة الأعمال ثم البحث بالاسم) ← حلقات المسلسل.
  /// يملأ الحقول في [item] نفسه ويرجع true عند النجاح.
  static Future<bool> ensurePlayable(Map<String, dynamic> item) async {
    if (urlsOf(item).isNotEmpty) return true;
    final id = '${item['id']}';
    if (VodSources.owns(id)) return VodSources.ensureUrl(item);

    bool take(Map src) {
      for (final k in UrlScrub.keys) {
        final v = src[k];
        if (v != null && '$v'.trim().isNotEmpty) item[k] = v;
      }
      return urlsOf(item).isNotEmpty;
    }

    try {
      final kind = '${item['kind'] ?? ''}';
      if (kind == 'episode') {
        final sid = item['series_row_id'];
        if (sid != null) {
          final j = await seriesEpisodes(sid);
          for (final s in (j['seasons'] is List ? j['seasons'] as List : const [])) {
            for (final e in (s is Map && s['episodes'] is List ? s['episodes'] as List : const [])) {
              if (e is Map && '${e['id']}' == id && take(e)) return true;
            }
          }
        }
        return false;
      }
      // 1) قائمة القنوات المخزّنة (رخيصة)
      for (final c in await channels()) {
        if ('${c['id']}' == id && take(c)) return true;
      }
      // 2) بحث بالاسم في الأفلام/المسلسلات وإيجاد نفس المعرّف
      final name = '${item['name'] ?? ''}'.trim();
      if (name.isNotEmpty) {
        final j = await _vodServer(kind: kind == 'movie' || kind == 'series' ? kind : '', q: name, limit: 40);
        for (final e in (j['data'] is List ? j['data'] as List : const [])) {
          if (e is Map && '${e['id']}' == id && take(e)) return true;
        }
      }
    } on SessionExpired {
      rethrow;
    } catch (_) {}
    return false;
  }


  // ---------------- Netnaija.film (مصدر VOD خارجي) ----------------
  static Future<Map<String, dynamic>> netnaijaHome() => _send('GET', '/netnaija/home');
  static Future<Map<String, dynamic>> netnaijaTrending({int page = 1, int perPage = 18}) =>
      _send('GET', '/netnaija/trending?page=$page&perPage=$perPage');
  static Future<Map<String, dynamic>> netnaijaDetail(String path) =>
      _send('GET', '/netnaija/detail?path=${Uri.encodeQueryComponent(path)}');
  static Future<Map<String, dynamic>> netnaijaStreams(String path) =>
      _send('GET', '/netnaija/streams?path=${Uri.encodeQueryComponent(path)}');
  static Future<Map<String, dynamic>> netnaijaSearch(String keyword, {int page = 1, int perPage = 20, int subjectType = 0}) =>
      _send('POST', '/netnaija/search', body: <String, dynamic>{
        'keyword': keyword, 'page': page, 'perPage': perPage, 'subjectType': subjectType,
      });

  // ---------------- Akwam (مصدر VOD إضافي) ----------------
  static Future<Map<String, dynamic>> akwamSearch(String q, {int limit = 20}) =>
      _send('GET', '/akwam/search?q=${Uri.encodeQueryComponent(q)}&limit=$limit');
  static Future<Map<String, dynamic>> akwamDetail(String url) =>
      _send('GET', '/akwam/detail?url=${Uri.encodeQueryComponent(url)}');
  static Future<Map<String, dynamic>> akwamEpisodes(String url) =>
      _send('GET', '/akwam/episodes?url=${Uri.encodeQueryComponent(url)}');
  static Future<Map<String, dynamic>> akwamStreams(String url) =>
      _send('GET', '/akwam/streams?url=${Uri.encodeQueryComponent(url)}');

  // ---------------- المشاهدة والبلاغات ----------------
  static Future<void> heartbeat(String channelName) async {
    try {
      await _send('POST', '/heartbeat', body: {'channel_name': channelName});
    } catch (_) {}
  }

  static Future<bool> report(dynamic channelId, [String reason = 'لا تعمل']) async {
    try {
      final j = await _send('POST', '/report-channel', body: {'channel_id': int.tryParse('$channelId'), 'reason': reason});
      return j['success'] == true;
    } catch (_) {
      return false;
    }
  }
}

/// نبضة كل دقيقة أثناء المشاهدة (تعرض "المشاهدة الآن" في اللوحة).
class HaHeartbeat {
  HaHeartbeat(this.channel);
  final String channel;
  Timer? _t;

  void start() {
    HaService.heartbeat(channel);
    _t = Timer.periodic(const Duration(seconds: 60), (_) => HaService.heartbeat(channel));
  }

  void stop() {
    _t?.cancel();
    _t = null;
  }
}

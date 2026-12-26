// lib/sources/moviebox_source.dart — المصدر (د): واجهة JSON (مدمج من HA_TV_MovieBox_Tester.py).
// المفتاح في إعداد السيرفر: "d". المعرّفات: mbx:<detailPath> للعمل، mbx:e:<موسم>:<حلقة>:<detailPath> للحلقة.
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' show md5;
import 'package:http/http.dart' as http;

import 'src_net.dart';

class MovieBoxSource {
  static const String prefix = 'mbx:';
  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const String _mainUrl = 'https://themoviebox.org';
  static const String _playApi = 'https://h5.aoneroom.com';
  static const String _playReferer = 'https://123movienow.cc/spa/videoPlayPage/movies/';

  static String get _api => SourceConfig.base('d') ?? 'https://h5-api.aoneroom.com/';
  static String get _bff => '${_api}wefeed-h5api-bff';

  static bool owns(String id) => id.startsWith(prefix);

  // معرّف التصنيفات كما في المصدر الأصلي: [العنوان, المعرّف, مسلسلات؟]
  static const List<List<Object>> _rankings = [
    ['أفلام هوليوود', '997144265920760504', false],
    ['ديزني', '3058742380078711608', false],
    ['أفلام إندونيسية', '6528093688173053896', false],
    ['رعب إندونيسي', '5848753831881965888', false],
    ['أفلام فلبينية', '606779077307122552', false],
    ['دراما كورية', '4380734070238626200', true],
    ['دراما صينية', '8624142774394406504', true],
    ['دراما إندونيسية', '5283462032510044280', true],
    ['دراما فلبينية', '8449223314756747760', true],
    ['رومانسية حزينة', '872031290915189720', true],
  ];

  static final http.Client _c = http.Client();
  static String? _bearer;
  static int _bearerUntil = 0;
  static final Map<String, Map<String, dynamic>> _detailCache = <String, Map<String, dynamic>>{};

  // ───────── شبكة ─────────

  static String _clientToken() {
    final ts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final digest = md5.convert(utf8.encode(ts.split('').reversed.join())).toString();
    return '$ts,$digest';
  }

  static Map<String, String> _baseHeaders() => {
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        'X-Client-Info': '{"timezone":"Asia/Jakarta"}',
        'X-Request-Lang': 'en',
        'x-site-domain': '',
        'Referer': '$_mainUrl/',
        'Origin': _mainUrl,
        'User-Agent': _ua,
      };

  static Map<String, String> _siteHeaders() => {
        ..._baseHeaders(),
        'X-Client-Token': _clientToken(),
      };

  static Future<dynamic> _json(http.Response r) async {
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    final body = utf8.decode(r.bodyBytes, allowMalformed: true);
    return jsonDecode(body);
  }

  static Future<dynamic> _get(String url, Map<String, String> headers, {int tries = 2}) async {
    Object? last;
    for (var i = 0; i < tries; i++) {
      try {
        final r = await _c.get(Uri.parse(url), headers: headers).timeout(const Duration(seconds: 30));
        if (r.statusCode >= 500 && i + 1 < tries) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          continue;
        }
        return await _json(r);
      } on TimeoutException {
        rethrow;
      } catch (e) {
        last = e;
      }
    }
    throw last ?? Exception('failed');
  }

  /// التوكن يأتي في ترويسة x-user من استجابة الصفحة الرئيسية (يحتاجه البحث فقط).
  /// التوكن يأتي من x-user في bootstrap، وصلاحيته قصيرة مثل جلسة الويب.
  static Future<String> _token({bool force = false}) async {
    if (!force && _bearer != null && _bearer!.isNotEmpty &&
        DateTime.now().millisecondsSinceEpoch < _bearerUntil) {
      return _bearer!;
    }
    final r = await _c
        .get(Uri.parse('$_bff/home?host=themoviebox.org'),
            headers: {..._siteHeaders(), 'Authorization': ''})
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw Exception('Bootstrap HTTP ${r.statusCode}');
    final raw = (r.headers['x-user'] ?? '').trim();
    var token = '';
    try {
      final value = jsonDecode(raw);
      if (value is Map) token = '${value['token'] ?? value['accessToken'] ?? ''}';
      if (value is String) token = value;
    } catch (_) {
      token = raw.toLowerCase().startsWith('bearer ') ? raw.substring(7).trim() : raw;
    }
    if (token.isEmpty) throw Exception('MovieBox bootstrap: token absent');
    _bearer = token;
    _bearerUntil = DateTime.now().millisecondsSinceEpoch + 25 * 60 * 1000;
    return token;
  }

  // ───────── تحويل العناصر ─────────

  static final RegExp _pathRe = RegExp(r'^[A-Za-z0-9._~\-]+$');

  static String _img(dynamic v) {
    final s = (v is Map ? txt(v, ['url']) : '$v').trim();
    if (s.startsWith('https://')) return s;
    if (s.startsWith('//')) return 'https:$s';
    return '';
  }

  static Map<String, dynamic>? _item(Map o, {bool? series}) {
    final path = txt(o, ['detailPath']);
    final title = txt(o, ['title', 'name']);
    if (path.isEmpty || title.isEmpty || !_pathRe.hasMatch(path)) return null;

    // قيم المصدر: 1 = فيلم، 2 = أنمي، 3 = مسلسل تلفزيوني.
    // لا نخلط الأنمي مع الأفلام أو المسلسلات.
    final type = int.tryParse('${o['subjectType'] ?? o['subject_type'] ?? ''}');
    // لا نعرض عناصر الرفوف/التصنيفات كأنها أفلام. MovieBox يميز
    // الأعمال القابلة للعرض بالنوع 1 (فيلم) أو 3 (مسلسل)؛ أما
    // عناصر الرفوف والأنواع الأخرى فلا تدخل شبكة الأفلام والمسلسلات.
    if (type != 1 && type != 3) return null;
    if (series != null && (series ? type != 3 : type != 1)) return null;
    final isSeries = type == 3;

    return mkItem(
      id: '$prefix$path',
      name: title,
      kind: isSeries ? 'series' : 'movie',
      logo: _img(o['cover']),
      backdrop: _img(o['stills'] ?? o['cover']),
      plot: txt(o, ['description']),
      year: txt(o, ['releaseDate']),
      rating: parseRating(o),
      tmdbId: txt(o, ['tmdbId', 'tmdb_id', 'theMovieDbId', 'themoviedb_id']),
    );
  }

  static List<Map<String, dynamic>> _items(List list, {bool? series}) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final e in list) {
      if (e is! Map) continue;
      final it = _item(e, series: series);
      if (it != null && seen.add('${it['id']}')) out.add(it);
    }
    return out;
  }

  static void _collect(dynamic v, List<Map> found) {
    if (v is Map) {
      if ('${v['detailPath'] ?? ''}'.isNotEmpty && ('${v['title'] ?? v['name'] ?? ''}'.isNotEmpty)) found.add(v);
      for (final c in v.values) {
        _collect(c, found);
      }
    } else if (v is List) {
      for (final c in v) {
        _collect(c, found);
      }
    }
  }

  // ───────── الكتالوج ─────────

  /// صفحة من الكتالوج: بحث إن وُجد q، وإلا الصفحة الرئيسية مفلترة بالنوع.
  static Future<List<Map<String, dynamic>>> catalog({required bool series, String q = '', int page = 1}) async {
    if (q.trim().isNotEmpty) {
      Future<dynamic> searchWith(String token) => _c.post(
            Uri.parse('$_bff/subject/search'),
            headers: {
              ..._baseHeaders(),
              'Authorization': 'Bearer $token',
              'Referer': '$_mainUrl/',
            },
            body: jsonEncode({
              'keyword': q.trim(),
              'page': page,
              'perPage': 28,
              'subjectType': 0,
            }),
          ).timeout(const Duration(seconds: 25)).then(_json);

      dynamic root;
      try {
        root = await searchWith(await _token());
      } catch (e) {
        final msg = '$e';
        if (msg.contains('HTTP 401') || msg.contains('HTTP 441')) {
          root = await searchWith(await _token(force: true));
        } else {
          rethrow;
        }
      }
      if (root is Map && (root['code'] == 401 || root['code'] == '401' ||
          root['code'] == 441 || root['code'] == '441')) {
        root = await searchWith(await _token(force: true));
      }
      final data = root is Map ? root['data'] : null;
      final list = data is Map
          ? (data['items'] ?? data['subjectList'] ?? data['list'])
          : null;
      return _items(list is List ? list : const [])
          .where((m) => (m['kind'] == 'series') == series)
          .toList();
    }
    if (page > 1) return const [];
    final root = await _home();
    final found = <Map>[];
    _collect(root is Map ? (root['data'] ?? root) : root, found);
    return _items(found).where((m) => (m['kind'] == 'series') == series).toList();
  }

  // الصفحة الرئيسية تُجلب مرة كل 5 دقائق وتُستخدم للكتالوج والصفوف معًا.
  static dynamic _homeRoot;
  static int _homeUntil = 0;
  static Future<dynamic>? _homeInflight;

  static Future<dynamic> _home() {
    if (_homeRoot != null && _homeUntil > DateTime.now().millisecondsSinceEpoch) return Future<dynamic>.value(_homeRoot);
    return _homeInflight ??= _get('$_bff/home?host=themoviebox.org', _siteHeaders()).then((r) {
      _homeRoot = r;
      _homeUntil = DateTime.now().millisecondsSinceEpoch + 300000;
      return r;
    }).whenComplete(() => _homeInflight = null);
  }

  /// يستخرج الصفوف كما يعرضها المصدر نفسه: أي كائن له عنوان وقائمة أعمال (detailPath) صفٌّ بذلك العنوان.
  static void _sections(dynamic v, List<MapEntry<String, List>> out, [String inherited = '']) {
    if (v is Map) {
      final title = txt(v, ['title', 'name', 'categoryName', 'label']);
      for (final k in const ['subjects', 'items', 'subjectList', 'list', 'data']) {
        final l = v[k];
        if (l is List && l.whereType<Map>().where((e) => '${e['detailPath'] ?? ''}'.isNotEmpty).length >= 3) {
          final t = title.isNotEmpty ? title : inherited;
          if (t.isNotEmpty) out.add(MapEntry(t, l));
        }
      }
      for (final e in v.entries) {
        _sections(e.value, out, title.isNotEmpty ? title : inherited);
      }
    } else if (v is List) {
      for (final c in v) {
        _sections(c, out, inherited);
      }
    }
  }

  /// صفحة من تصنيف (ranking list).
  static Future<List<Map<String, dynamic>>> rankingPage(String id, bool series, int page, {int per = 12}) async {
    final root = await _get(
        '$_bff/ranking-list/content?id=${Uri.encodeComponent(id)}&page=$page&perPage=$per', _siteHeaders());
    final data = root is Map ? root['data'] : null;
    final list = data is Map ? (data['subjectList'] ?? data['items']) : null;
    return _items(list is List ? list : const [], series: series);
  }

  /// صفوف التصنيفات؛ تصنيف يفشل يُتجاوز دون أن يمنع بقية الصفوف.
  static Future<List<Map<String, dynamic>>> shelves({required bool series}) async {
    try {
      final root = await _home();
      final secs = <MapEntry<String, List>>[];
      _sections(root is Map ? (root['data'] ?? root) : root, secs);
      final seen = <String>{};
      final out = <Map<String, dynamic>>[];
      for (final s in secs) {
        final items = _items(s.value).where((m) => (m['kind'] == 'series') == series).toList();
        if (items.length < 3 || !seen.add(s.key.toLowerCase())) continue;
        out.add(<String, dynamic>{'title': s.key.trim(), 'id': '', 'items': items});
      }
      if (out.isNotEmpty) return out;
    } catch (e) {
      srcLog('d', e);
    }
    return _rankingShelves(series: series); // احتياطي إن لم تُرجع الرئيسية صفوفًا
  }

  static Future<List<Map<String, dynamic>>> _rankingShelves({required bool series}) async {
    final rows = _rankings.where((r) => r[2] == series);
    final res = await Future.wait(rows.map((r) async {
      try {
        final items = await rankingPage(r[1] as String, series, 1);
        if (items.isEmpty) return null;
        return <String, dynamic>{'title': r[0], 'id': r[1], 'items': items};
      } catch (e) {
        srcLog('d', e);
        return null;
      }
    }));
    return res.whereType<Map<String, dynamic>>().toList();
  }

  // ───────── التفاصيل والمواسم ─────────

  static String _pathOf(String id) {
    final s = id.substring(prefix.length);
    final p = s.startsWith('e:') ? s.split(':').skip(3).join(':') : s;
    if (!_pathRe.hasMatch(p)) throw const FormatException('bad id');
    return p;
  }

  static Future<Map<String, dynamic>> _detailRoot(String path) async {
    final hit = _detailCache[path];
    if (hit != null) return hit;
    final encoded = Uri.encodeComponent(path);
    Map<String, dynamic>? primary;
    Object? primaryError;
    try {
      final root = await _get('$_bff/detail?detailPath=$encoded', _siteHeaders());
      final data = root is Map ? root['data'] : null;
      if (data is Map && _findSubject(data).isNotEmpty) {
        primary = Map<String, dynamic>.from(data);
      }
    } catch (e) {
      primaryError = e;
    }
    if (primary == null) {
      try {
        final fallback = await _get(
          '$_playApi/wefeed-h5-bff/web/subject/detail?detailPath=$encoded',
          {..._baseHeaders(), 'Referer': 'https://123movienow.cc/'},
        );
        final data = fallback is Map ? fallback['data'] : null;
        if (data is Map && _findSubject(data).isNotEmpty) {
          primary = Map<String, dynamic>.from(data);
        } else {
          throw const FormatException('detail fallback has no subject');
        }
      } catch (e) {
        throw Exception('MovieBox detail failed; primary=$primaryError; fallback=$e');
      }
    }
    final result = primary;
    if (result == null) throw const FormatException('detail response has no subject/resource');
    if (_detailCache.length >= 40) _detailCache.remove(_detailCache.keys.first);
    return _detailCache[path] = result;
  }

  static Map _findSubject(dynamic root) {
    if (root is! Map) return const {};
    final data = root['data'] is Map ? root['data'] as Map : root;
    if (data['subject'] is Map) return data['subject'] as Map;
    if (data['resource'] is Map) return data;
    return const {};
  }

  static Future<Map<String, dynamic>> detail(String id) async {
    final d = await _detailRoot(_pathOf(id));
    final s = d['subject'] is Map ? d['subject'] as Map : d;
    if (s.isEmpty) throw const FormatException('no subject');
    final out = <String, dynamic>{};
    final plot = txt(s, ['description']);
    if (plot.isNotEmpty) out['plot'] = plot;
    final y = int.tryParse(RegExp(r'\d{4}').firstMatch(txt(s, ['releaseDate']))?.group(0) ?? '');
    if (y != null) out['year'] = y;
    final r = parseRating(s);
    if (r != null) out['rating'] = r;
    final cover = _img(s['cover']);
    if (cover.isNotEmpty) out['logo_url'] = cover;
    final tr = txt(s, ['trailer']);
    if (tr.startsWith('https://')) out['trailer'] = tr;
    return out;
  }

  static Future<List<Map<String, dynamic>>> seasons(String id) async {
    final path = _pathOf(id);
    final d = await _detailRoot(path);
    final res = d['resource'];
    final list = res is Map && res['seasons'] is List ? res['seasons'] as List : const [];
    final subject = _findSubject(d);
    final logo = _img(subject['cover']);
    final out = <Map<String, dynamic>>[];
    for (final s in list) {
      if (s is! Map) continue;
      final se = int.tryParse('${s['se']}');
      if (se == null || se < 1) continue;
      final eps = <int>[];
      final allEp = s['allEp'];
      if (allEp is List) {
        for (final value in allEp) {
          final n = int.tryParse('$value');
          if (n != null && n > 0) eps.add(n);
        }
      } else if (allEp is String && allEp.trim().isNotEmpty) {
        for (final value in allEp.split(',')) {
          final n = int.tryParse(value.trim());
          if (n != null && n > 0) eps.add(n);
        }
      }
      if (eps.isEmpty) {
        var last = int.tryParse(txt(s, ['maxEp'])) ?? 0;
        if (last > 500) last = 500;
        for (var n = 1; n <= last; n++) {
          eps.add(n);
        }
      }
      if (eps.isEmpty) continue;
      out.add({
        'season': se,
        'episodes': [
          for (final n in eps)
            mkItem(
              id: '${prefix}e:$se:$n:$path',
              name: 'الحلقة $n',
              kind: 'episode',
              logo: logo,
              season: se,
              episode: n,
              seriesId: id,
            ),
        ],
      });
    }
    out.sort((a, b) => (a['season'] as int).compareTo(b['season'] as int));
    return out;
  }

  // ───────── التشغيل ─────────

  static String _playHeaders(String path, String subjectId, String se, String ep) {
    final ref = '$_playReferer$path?id=$subjectId&type=/movie/detail&detailSe=$se&detailEp=$ep&lang=en';
    return '|Referer=${Uri.encodeComponent(ref)}&User-Agent=${Uri.encodeComponent(_ua)}';
  }

  /// روابط التشغيل [{url, quality}]؛ الرابط يحمل ترويسات Referer/User-Agent بأسلوب Kodi ويفهمها المشغّل.
  static final Map<String, List<Object>> _streamCache = <String, List<Object>>{}; // id -> [انتهاء، الروابط]
  static final Map<String, Future<List<Map<String, String>>>> _streamInflight = <String, Future<List<Map<String, String>>>>{};

  /// كاش قصير (دقيقتان، الروابط موقّعة) + دمج الطلبات المتطابقة: التشغيل والترجمة والتحضير المسبق لا يكرّرون الطلب.
  static Future<List<Map<String, String>>> streams(String id) {
    final hit = _streamCache[id];
    if (hit != null && (hit[0] as int) > DateTime.now().millisecondsSinceEpoch) return Future.value(hit[1] as List<Map<String, String>>);
    return _streamInflight[id] ??= _loadStreams(id).then((v) {
      if (v.isNotEmpty) {
        if (_streamCache.length >= 30) _streamCache.remove(_streamCache.keys.first);
        _streamCache[id] = <Object>[DateTime.now().millisecondsSinceEpoch + 120000, v];
      }
      return v;
    }).whenComplete(() {
      _streamInflight.remove(id);
    });
  }

  static String _streamQuality(Map st) {
    final value = txt(st, ['resolution', 'resolutions', 'quality', 'label', 'name']);
    if (value.isEmpty) return 'Auto';
    return RegExp(r'^\d+$').hasMatch(value) ? '${value}p' : value;
  }

  static List<Map> _extractStreams(dynamic root) {
    final found = <Map>[];
    void walk(dynamic value, [int depth = 0]) {
      if (depth > 8) return;
      if (value is Map) {
        for (final key in const ['streams', 'hls', 'dash']) {
          final list = value[key];
          if (list is List) {
            found.addAll(list.whereType<Map>());
          } else if (list is Map) {
            found.add(list);
          }
        }
        for (final child in value.values) {
          if (child is Map || child is List) walk(child, depth + 1);
        }
      } else if (value is List) {
        for (final child in value) {
          if (child is Map || child is List) walk(child, depth + 1);
        }
      }
    }
    walk(root);
    final seen = <String>{};
    return [
      for (final st in found)
        if (txt(st, ['url', 'playUrl', 'src']).startsWith('https://') &&
            seen.add(txt(st, ['url', 'playUrl', 'src'])))
          st,
    ];
  }

  static Future<Map<String, dynamic>> _playInfo(
    String subjectId,
    String path,
    String season,
    String episode,
  ) async {
    final query = <String, String>{
      'subjectId': subjectId,
      'se': season,
      'ep': episode,
      'detail_path': path,
    };
    final url = Uri.parse('$_playApi/wefeed-h5-bff/web/subject/play')
        .replace(queryParameters: query)
        .toString();
    final ref = '$_playReferer$path?id=${Uri.encodeComponent(subjectId)}'
        '&type=/movie/detail&detailSe=$season&detailEp=$episode&lang=en';
    final response = await _c.get(
      Uri.parse(url),
      headers: {
        'Accept': 'application/json',
        'User-Agent': _ua,
        'X-Client-Info': '{"timezone":"Asia/Jakarta"}',
        'X-Vip-Restrict': '0',
        'Referer': ref,
        'Origin': 'https://123movienow.cc',
      },
    ).timeout(const Duration(seconds: 35));
    final data = await _json(response);
    return data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};
  }

  static Future<List<Map<String, String>>> _loadStreams(String id) async {
    final raw = id.substring(prefix.length);
    var season = '0', episode = '0';
    if (raw.startsWith('e:')) {
      final parts = raw.split(':');
      if (parts.length < 4) return const [];
      season = parts[1];
      episode = parts[2];
    }
    final path = _pathOf(id);
    final detail = await _detailRoot(path);
    final subject = _findSubject(detail);
    final subjectId = txt(subject, ['subjectId']);
    if (subjectId.isEmpty) return const [];

    final dubs = subject['dubs'] is List ? subject['dubs'] as List : const [];
    final candidates = <Map<String, String>>[];
    for (final dub in dubs) {
      if (dub is! Map) continue;
      final dubId = txt(dub, ['subjectId', 'id']);
      if (dubId.isEmpty) continue;
      candidates.add({
        'id': dubId,
        'type': txt(dub, ['type']),
      });
    }
    // السكربت العامل يجرّب الأنواع المفضلة أولاً ثم بقية الدبلجات.
    candidates.sort((a, b) {
      int rank(String type) => (type == '5' || type == '0') ? 0 : 1;
      return rank(a['type']!).compareTo(rank(b['type']!));
    });
    if (!candidates.any((c) => c['id'] == subjectId)) {
      candidates.add({'id': subjectId, 'type': 'original'});
    }

    final out = <Map<String, String>>[];
    final seen = <String>{};
    for (final candidate in candidates) {
      try {
        final root = await _playInfo(candidate['id']!, path, season, episode);
        final payload = root['data'] is Map ? root['data'] as Map : root;
        if (payload['hasResource'] == false) continue;
        for (final st in _extractStreams(root)) {
          if (st['vipLocked'] == true || st['drm'] != null && st['drm'] != false ||
              st['isDrm'] == true) continue;
          final url = txt(st, ['url', 'playUrl', 'src']);
          if (!url.startsWith('https://') || !seen.add(url)) continue;
          final quality = _streamQuality(st);
          final ref = '$_playReferer$path?id=${Uri.encodeComponent(candidate['id']!)}'
              '&type=/movie/detail&detailSe=$season&detailEp=$episode&lang=en';
          out.add({
            'url': '$url|Referer=${Uri.encodeComponent(ref)}&User-Agent=${Uri.encodeComponent(_ua)}',
            'quality': quality,
            'id': txt(st, ['id']),
            'sid': candidate['id']!,
            'se': season,
            'ep': episode,
          });
        }
      } catch (e) {
        srcLog('d-play', e);
      }
    }
    int height(Map<String, String> stream) =>
        int.tryParse(RegExp(r'\d+').firstMatch(stream['quality'] ?? '')?.group(0) ?? '') ?? 0;
    out.sort((a, b) => height(b).compareTo(height(a)));
    return out;
  }

  /// ترجمات المصدر [{lang, url}] لأفضل رابط تشغيل (غير موصولة بالمشغّل بعد).
  static Future<List<Map<String, String>>> captions(String id) async {
    final st = await streams(id);
    if (st.isEmpty) return const [];
    final path = _pathOf(id);
    final first = st.firstWhere((s) => (s['id'] ?? '').isNotEmpty, orElse: () => st.first);
    if ((first['id'] ?? '').isEmpty) return const [];
    final ref =
        '$_playReferer$path?id=${first['sid']}&type=/movie/detail&detailSe=${first['se']}&detailEp=${first['ep']}&lang=en';
    final root = await _get(
      '$_bff/subject/caption?format=MP4&id=${Uri.encodeComponent(first['id']!)}'
      '&subjectId=${Uri.encodeComponent(first['sid']!)}&detailPath=${Uri.encodeComponent(path)}',
      {..._baseHeaders(), 'X-Vip-Restrict': '0', 'Referer': ref},
    );
    final data = root is Map ? root['data'] : null;
    final caps = data is Map && data['captions'] is List ? data['captions'] as List : const [];
    return [
      for (final c in caps)
        if (c is Map && txt(c, ['url']).startsWith('https://')) {'lang': txt(c, ['lanName', 'lan']), 'code': txt(c, ['lan']).toLowerCase(), 'url': txt(c, ['url'])},
    ];
  }

  static final Map<String, List<Map<String, String>>> _capCache = <String, List<Map<String, String>>>{};

  /// رابط ترجمة المصدر للغة (ar | en | fr) أو null.
  static Future<String?> captionUrl(String id, String lang) async {
    var caps = _capCache[id];
    if (caps == null) {
      caps = await captions(id);
      if (_capCache.length >= 20) _capCache.remove(_capCache.keys.first);
      _capCache[id] = caps;
    }
    final names = <String, List<String>>{
      'ar': ['ar', 'arab', 'عرب'],
      'en': ['en', 'engl'],
      'fr': ['fr', 'fre', 'fran'],
    }[lang];
    if (names == null) return null;
    for (final c in caps) {
      final code = c['code'] ?? '';
      final name = (c['lang'] ?? '').toLowerCase();
      if (code == lang || code.startsWith('$lang-') || code.startsWith('${lang}_') || names.skip(1).any((n) => name.contains(n))) return c['url'];
    }
    return null;
  }
}

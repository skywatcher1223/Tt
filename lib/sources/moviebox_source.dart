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
        'User-Agent': _ua,
        'X-Client-Info': '{"timezone":"Asia/Jakarta"}',
        'Origin': _mainUrl,
      };

  static Map<String, String> _siteHeaders() => {
        ..._baseHeaders(),
        'X-Request-Lang': 'en',
        'X-Client-Token': _clientToken(),
        'Referer': '$_mainUrl/',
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
        final r = await _c.get(Uri.parse(url), headers: headers).timeout(const Duration(seconds: 10));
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
  static Future<String> _token({bool force = false}) async {
    if (!force && _bearer != null && _bearer!.isNotEmpty && _bearerUntil > DateTime.now().millisecondsSinceEpoch) return _bearer!;
    final r = await _c
        .get(Uri.parse('$_bff/home?host=themoviebox.org'), headers: {..._siteHeaders(), 'Authorization': ''})
        .timeout(const Duration(seconds: 10));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    final raw = (r.headers['x-user'] ?? '').trim();
    var t = raw;
    try {
      final p = jsonDecode(raw);
      if (p is Map) t = '${p['token'] ?? p['accessToken'] ?? ''}';
      if (p is String) t = p;
    } catch (_) {
      if (raw.toLowerCase().startsWith('bearer ')) t = raw.substring(7).trim();
    }
    if (t.isEmpty) throw Exception('no token');
    _bearer = t;
    _bearerUntil = DateTime.now().millisecondsSinceEpoch + const Duration(minutes: 25).inMilliseconds;
    return t;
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
    // MovieBox subjectType: 1 = Film, 2 = Anime, 3 = TV series.
    // Anime is intentionally excluded from the Movies/Series catalog.
    final type = int.tryParse('${o['subjectType'] ?? ''}');
    if (series == null && type != 1 && type != 3) return null;
    final isSeries = series ?? type == 3;
    final item = mkItem(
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
    // Keep source classification metadata for strict Kids-page filtering.
    for (final key in const [
      'genre', 'genres', 'genreList', 'genreNames', 'genre_names',
      'categories', 'category', 'tags', 'keywords', 'content_tags',
      'certification', 'ageRating',
    ]) {
      if (o.containsKey(key) && o[key] != null) item[key] = o[key];
    }
    return item;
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
      final payload = jsonEncode({'keyword': q.trim(), 'page': page, 'perPage': 28, 'subjectType': 0});
      late http.Response r;
      for (var attempt = 0; attempt < 2; attempt++) {
        final token = await _token(force: attempt > 0);
        r = await _c
            .post(
              Uri.parse('$_bff/subject/search'),
              headers: {
                ..._baseHeaders(),
                'Content-Type': 'application/json',
                'Authorization': 'Bearer $token',
                'X-Request-Lang': 'en',
                'Referer': '$_mainUrl/',
              },
              body: payload,
            )
            .timeout(const Duration(seconds: 20));
        final bodyText = utf8.decode(r.bodyBytes, allowMalformed: true);
        final expired = r.statusCode == 401 || bodyText.contains('JWT token has expired') ||
            RegExp(r'"code"\s*:\s*(401|441)').hasMatch(bodyText);
        if (expired && attempt == 0) continue;
        break;
      }
      final root = await _json(r);
      final data = root is Map ? root['data'] : null;
      final rawList = data is Map ? (data['items'] ?? data['subjectList'] ?? data['list']) : null;
      final list = rawList is List ? rawList : const [];
      return _items(list).where((m) => (m['kind'] == 'series') == series).toList();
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

  static Map<String, dynamic>? _subjectOf(dynamic root) {
    final payload = root is Map && root['data'] is Map ? root['data'] : root;
    if (payload is! Map) return null;
    if (payload['subject'] is Map) return Map<String, dynamic>.from(payload['subject'] as Map);
    // Some MovieBox responses put resource beside the subject object.
    if (payload['resource'] is Map) return Map<String, dynamic>.from(payload);
    return null;
  }

  static Future<Map<String, dynamic>> _detailRoot(String path) async {
    final hit = _detailCache[path];
    if (hit != null) return hit;
    final encoded = Uri.encodeQueryComponent(path);
    dynamic root;
    try {
      root = await _get('$_bff/detail?detailPath=$encoded', _siteHeaders());
      if (_subjectOf(root) == null) throw const FormatException('detail response has no subject');
    } catch (primaryError) {
      // The tester uses the web BFF as a fallback when the API detail endpoint
      // returns an incomplete payload.
      root = await _get(
        '$_playApi/wefeed-h5-bff/web/subject/detail?detailPath=$encoded',
        {..._baseHeaders(), 'Referer': 'https://123movienow.cc/'},
      );
      if (_subjectOf(root) == null) rethrow;
    }
    final data = root is Map && root['data'] is Map ? root['data'] : root;
    if (data is! Map) throw const FormatException('no data');
    if (_detailCache.length >= 40) _detailCache.remove(_detailCache.keys.first);
    return _detailCache[path] = Map<String, dynamic>.from(data);
  }

  static Future<Map<String, dynamic>> detail(String id) async {
    final d = await _detailRoot(_pathOf(id));
    final s = _subjectOf({'data': d});
    if (s == null) throw const FormatException('no subject');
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

  // MovieBox لا يضع seasons دائمًا في المسار نفسه؛ قد تكون داخل
  // data.resource أو data.subject.resource أو داخل غلاف إضافي.
  static List _findSeasonList(dynamic value, [int depth = 0]) {
    if (depth > 9) return const [];
    if (value is Map) {
      final direct = value['seasons'];
      if (direct is List && direct.isNotEmpty) return direct;
      // جرّب الحاويات المتوقعة أولًا قبل البحث العام.
      for (final key in const ['resource', 'subject', 'data', 'detail', 'result']) {
        final found = _findSeasonList(value[key], depth + 1);
        if (found.isNotEmpty) return found;
      }
      for (final child in value.values) {
        final found = _findSeasonList(child, depth + 1);
        if (found.isNotEmpty) return found;
      }
    } else if (value is List) {
      for (final child in value) {
        final found = _findSeasonList(child, depth + 1);
        if (found.isNotEmpty) return found;
      }
    }
    return const [];
  }

  static Future<Map<String, dynamic>?> _fallbackDetail(String path) async {
    try {
      final encoded = Uri.encodeQueryComponent(path);
      final root = await _get(
        '$_playApi/wefeed-h5-bff/web/subject/detail?detailPath=$encoded',
        {..._baseHeaders(), 'Referer': 'https://123movienow.cc/'},
      );
      final payload = root is Map && root['data'] is Map ? root['data'] : root;
      if (payload is Map && _findSeasonList(payload).isNotEmpty) {
        final result = Map<String, dynamic>.from(payload);
        _detailCache[path] = result;
        return result;
      }
    } catch (e) {
      srcLog('d-seasons-fallback', e);
    }
    return null;
  }

  static List<int> _episodeNumbers(Map season) {
    final result = <int>{};
    final all = season['allEp'];
    if (all is List) {
      for (final item in all) {
        final raw = item is Map ? txt(item, ['ep', 'episode', 'episodeNumber', 'number', 'id']) : '$item';
        final n = int.tryParse(raw);
        if (n != null && n > 0) result.add(n);
      }
    } else if (all != null && '$all'.trim().isNotEmpty) {
      for (final item in '$all'.split(RegExp(r'[,;\s]+'))) {
        final n = int.tryParse(item.trim());
        if (n != null && n > 0) result.add(n);
      }
    }
    if (result.isEmpty) {
      var max = int.tryParse(txt(season, ['maxEp', 'episodeCount', 'totalEpisodes'])) ?? 0;
      if (max > 500) max = 500;
      for (var n = 1; n <= max; n++) {
        result.add(n);
      }
    }
    return result.toList()..sort();
  }

  static Future<List<Map<String, dynamic>>> seasons(String id) async {
    final path = _pathOf(id);
    var d = await _detailRoot(path);
    var list = _findSeasonList(d);
    // إذا أعاد endpoint الأساسي بيانات العنوان دون المواسم، جرّب web BFF أيضًا.
    if (list.isEmpty) {
      final fallback = await _fallbackDetail(path);
      if (fallback != null) {
        d = fallback;
        list = _findSeasonList(d);
      }
    }
    final subject = _subjectOf({'data': d}) ?? <String, dynamic>{};
    final logo = _img(subject['cover']);
    final out = <Map<String, dynamic>>[];
    for (final rawSeason in list) {
      if (rawSeason is! Map) continue;
      final se = int.tryParse(txt(rawSeason, ['se', 'season', 'seasonNumber'])) ?? 1;
      if (se < 1) continue;
      final eps = _episodeNumbers(rawSeason);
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

  static Future<List<Map<String, String>>> _loadStreams(String id) async {
    final path = _pathOf(id);
    var se = '0', ep = '0';
    final encodedId = id.substring(prefix.length);
    if (encodedId.startsWith('e:')) {
      final p = encodedId.split(':');
      if (p.length < 4) return const [];
      se = p[1];
      ep = p[2];
    }

    final detail = await _detailRoot(path);
    final subject = _subjectOf({'data': detail}) ?? <String, dynamic>{};
    final baseId = txt(subject, ['subjectId', 'id']);
    final dubs = subject['dubs'] is List ? subject['dubs'] as List : const [];
    final candidates = <Map<String, String>>[];
    final seenIds = <String>{};
    for (final dub in dubs) {
      if (dub is! Map) continue;
      final sid = txt(dub, ['subjectId', 'id']);
      if (sid.isEmpty || !seenIds.add(sid)) continue;
      candidates.add({
        'id': sid,
        'type': txt(dub, ['type']),
        'name': txt(dub, ['name', 'lanName', 'lang', 'language']),
      });
    }
    if (baseId.isNotEmpty && seenIds.add(baseId)) {
      candidates.add({'id': baseId, 'type': 'original', 'name': 'Original'});
    }
    candidates.sort((a, b) {
      int rank(Map<String, String> v) => (v['type'] == '5' || v['type'] == '0') ? 0 : 1;
      return rank(a).compareTo(rank(b));
    });

    final configs = <List<String>>[
      [se, ep],
      if (se == '0' && ep == '0') ['1', '1'],
    ];
    final out = <Map<String, String>>[];
    final seenUrls = <String>{};
    for (final candidate in candidates) {
      for (final cfg in configs) {
        try {
          final sid = candidate['id']!;
          final ref = '$_playReferer$path?id=${Uri.encodeQueryComponent(sid)}'
              '&type=/movie/detail&detailSe=${cfg[0]}&detailEp=${cfg[1]}&lang=en';
          final uri = Uri.parse('$_playApi/wefeed-h5-bff/web/subject/play').replace(queryParameters: {
            'subjectId': sid,
            'se': cfg[0],
            'ep': cfg[1],
            'detail_path': path,
          });
          final root = await _get(uri.toString(), {
            ..._baseHeaders(),
            'X-Vip-Restrict': '0',
            'Referer': ref,
            'Origin': 'https://123movienow.cc',
          });
          final data = root is Map ? (root['data'] ?? root) : root;
          if (data is Map && data['hasResource'] == false) continue;

          final found = <Map>[];
          void walk(dynamic value, [int depth = 0]) {
            if (depth > 8) return;
            if (value is Map) {
              for (final key in const ['streams', 'hls', 'dash']) {
                final v = value[key];
                if (v is List) {
                  found.addAll(v.whereType<Map>());
                } else if (v is Map) {
                  found.add(v);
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

          for (final st in found) {
            if (st['vipLocked'] == true || st['drm'] != null && st['drm'] != false || st['isDrm'] == true) continue;
            final u = txt(st, ['url', 'playUrl', 'src']);
            if (!u.startsWith('https://') || u.length > 4096 ||
                u.toLowerCase().contains('please_update') ||
                u.toLowerCase().contains('update_app') ||
                u.toLowerCase().contains('macdn.aoneroom.com/other/')) continue;
            if (!seenUrls.add(u)) continue;
            var quality = txt(st, ['resolution', 'quality', 'label', 'name']);
            if (quality.isEmpty) quality = 'Auto';
            if (RegExp(r'^\d+$').hasMatch(quality)) quality += 'p';
            out.add({
              'url': u + _playHeaders(path, sid, cfg[0], cfg[1]),
              'quality': quality,
              'id': txt(st, ['id']),
              'sid': sid,
              'se': cfg[0],
              'ep': cfg[1],
              'dub': candidate['name'] ?? '',
              'kind': txt(st, ['format', 'type']),
            });
          }
        } catch (e) {
          srcLog('d', e);
        }
      }
    }
    int resolution(Map<String, String> v) => int.tryParse((v['quality'] ?? '').replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    out.sort((a, b) => resolution(b).compareTo(resolution(a)));
    return out.take(30).toList();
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

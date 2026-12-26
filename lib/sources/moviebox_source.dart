// lib/sources/moviebox_source.dart — MovieBox عبر HA TV Backend.
// المعرّفات: mbx:<detailPath> للعمل، mbx:e:<موسم>:<حلقة>:<detailPath> للحلقة.
import '../ha_service.dart';
import 'src_net.dart';

class MovieBoxSource {
  static const String prefix = 'mbx:';

  static bool owns(String id) => id.startsWith(prefix);

  static Uri _endpoint(String path, [Map<String, String>? query]) =>
      Uri(path: path, queryParameters: query);

  /// كل اتصالات MovieBox تمر عبر HA TV Backend وبمصادقة الجهاز.
  static Future<Map<String, dynamic>> _apiGet(String path, [Map<String, String>? query]) async {
    final root = await HaService.movieBoxGet(_endpoint(path, query).toString());
    if (root['success'] != true) {
      throw Exception((root['message'] ?? 'تعذّر الاتصال بمصدر MovieBox').toString());
    }
    return root;
  }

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

  static final Map<String, Map<String, dynamic>> _detailCache = <String, Map<String, dynamic>>{};

  // ───────── تحويل العناصر ─────────

  static final RegExp _pathRe = RegExp(r'^[\p{L}\p{N}._~-]+$', unicode: true);

  static String _img(dynamic v) {
    final s = (v is Map ? txt(v, ['url']) : '$v').trim();
    if (s.startsWith('https://')) return s;
    if (s.startsWith('//')) return 'https:$s';
    return '';
  }

  static Map<String, dynamic>? _item(Map o, {bool? series}) {
    final path = txt(o, ['detailPath', 'detail_path']);
    final title = txt(o, ['title', 'name']);
    if (path.isEmpty || title.isEmpty || !_pathRe.hasMatch(path)) return null;
    final isSeries = series ?? ('${o['subjectType']}' == '3');
    return mkItem(
      id: '$prefix$path',
      name: title,
      kind: isSeries ? 'series' : 'movie',
      logo: _img(o['cover'] ?? o['poster']),
      backdrop: _img(o['stills'] ?? o['cover'] ?? o['poster']),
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
  static List<Map> _backendItems(dynamic value) {
    if (value is! List) return const [];
    final out = <Map>[];
    for (final entry in value) {
      if (entry is! Map) continue;
      final row = Map<String, dynamic>.from(entry);
      final raw = row['raw'] is Map ? Map<String, dynamic>.from(row['raw'] as Map) : <String, dynamic>{};
      raw['detailPath'] ??= row['detailPath'] ?? row['detail_path'];
      raw['title'] ??= row['title'] ?? row['name'];
      raw['subjectType'] ??= row['subjectType'] ?? (row['type'] == 'series' ? 3 : 1);
      raw['cover'] ??= row['poster'] ?? row['cover'];
      raw['releaseDate'] ??= row['year'];
      out.add(raw);
    }
    return out;
  }

  static Future<List<Map<String, dynamic>>> catalog({required bool series, String q = '', int page = 1}) async {
    if (q.trim().isNotEmpty) {
      final root = await _apiGet('/moviebox/search', {
        'q': q.trim(),
        'page': '$page',
        'type': series ? 'series' : 'movie',
      });
      return _items(_backendItems(root['results']), series: series);
    }
    // الصفحة الرئيسية قد تُرجع بيانات خاماً لا تحتوي detailPath بالشكل
    // الذي يحتاجه التطبيق؛ لذلك نعتمد قوائم التصنيفات من Backend كمسار أساسي.
    // هذا يدعم الصفحات التالية أيضاً بدلاً من إرجاع قائمة فارغة بعد الصفحة الأولى.
    final rows = _rankings.where((r) => r[2] == series).toList();
    final batches = await Future.wait(rows.map((r) async {
      try {
        return await rankingPage(r[1] as String, series, page, per: 24);
      } catch (e) {
        srcLog('d-catalog-${r[1]}', e);
        return <Map<String, dynamic>>[];
      }
    }));
    final seen = <String>{};
    return [
      for (final batch in batches)
        for (final item in batch)
          if (seen.add('${item['id']}')) item,
    ];
  }

  // الصفحة الرئيسية تُجلب مرة كل 5 دقائق وتُستخدم للكتالوج والصفوف معًا.
  static dynamic _homeRoot;
  static int _homeUntil = 0;
  static Future<dynamic>? _homeInflight;

  static Future<dynamic> _home() {
    if (_homeRoot != null && _homeUntil > DateTime.now().millisecondsSinceEpoch) return Future<dynamic>.value(_homeRoot);
    return _homeInflight ??= _apiGet('/moviebox/home').then((root) {
      final raw = root['raw'] ?? root['data'] ?? root;
      _homeRoot = raw;
      _homeUntil = DateTime.now().millisecondsSinceEpoch + 300000;
      return raw;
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
    final root = await _apiGet('/moviebox/ranking', {'id': id, 'page': '$page', 'perPage': '$per'});
    return _items(_backendItems(root['results']), series: series);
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
    final root = await _apiGet('/moviebox/detail', {'detail_path': path});
    if (root['subject'] is! Map) throw const FormatException('no subject');
    if (_detailCache.length >= 40) _detailCache.remove(_detailCache.keys.first);
    return _detailCache[path] = root;
  }

  static Future<Map<String, dynamic>> detail(String id) async {
    final d = await _detailRoot(_pathOf(id));
    final s = d['subject'] as Map;
    final out = <String, dynamic>{};
    final plot = txt(s, ['plot', 'description']);
    if (plot.isNotEmpty) out['plot'] = plot;
    final y = int.tryParse(txt(s, ['year']).replaceAll(RegExp(r'[^0-9]'), ''));
    if (y != null && y > 0) out['year'] = y;
    final r = parseRating(s);
    if (r != null) out['rating'] = r;
    final cover = _img(s['poster'] ?? s['cover']);
    if (cover.isNotEmpty) out['logo_url'] = cover;
    final tr = txt(s, ['trailer']);
    if (tr.startsWith('https://')) out['trailer'] = tr;
    return out;
  }

  static Future<List<Map<String, dynamic>>> seasons(String id) async {
    final path = _pathOf(id);
    final d = await _detailRoot(path);
    final list = d['seasons'] is List ? d['seasons'] as List : const [];
    final subject = d['subject'] is Map ? d['subject'] as Map : const {};
    final logo = _img(subject['poster'] ?? subject['cover']);
    final out = <Map<String, dynamic>>[];
    for (final season in list) {
      if (season is! Map) continue;
      final se = int.tryParse('${season['season'] ?? ''}');
      if (se == null || se < 1) continue;
      final rawEpisodes = season['episodes'];
      final eps = rawEpisodes is List
          ? rawEpisodes.map((e) => int.tryParse('$e') ?? 0).where((n) => n > 0).toList()
          : <int>[];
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

  static String _headerSuffix(dynamic value) {
    if (value is! Map || value.isEmpty) return '';
    final parts = <String>[];
    for (final entry in value.entries) {
      final key = '${entry.key}'.trim();
      final val = '${entry.value}'.trim();
      if (key.isEmpty || val.isEmpty) continue;
      parts.add('$key=${Uri.encodeComponent(val)}');
    }
    return parts.isEmpty ? '' : '|${parts.join('&')}';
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
    final s = id.substring(prefix.length);
    var se = '0', ep = '0';
    if (s.startsWith('e:')) {
      final p = s.split(':');
      se = p[1];
      ep = p[2];
    }
    final path = _pathOf(id);
    final root = await _apiGet('/moviebox/play', {
      'detail_path': path,
      'season': se,
      'episode': ep,
    });
    final subjectId = txt(root, ['subject_id']);
    final list = root['streams'] is List ? root['streams'] as List : const [];
    final out = <Map<String, String>>[];
    for (final entry in list) {
      if (entry is! Map) continue;
      final url = txt(entry, ['url']);
      if (!url.startsWith('https://')) continue;
      final sid = txt(entry, ['dub_id']).isNotEmpty ? txt(entry, ['dub_id']) : subjectId;
      final playSeason = txt(entry, ['play_season']).isNotEmpty ? txt(entry, ['play_season']) : se;
      final playEpisode = txt(entry, ['play_episode']).isNotEmpty ? txt(entry, ['play_episode']) : ep;
      final quality = txt(entry, ['quality', 'resolution']);
      out.add({
        'url': url + _headerSuffix(entry['headers']),
        'quality': quality.isEmpty ? 'Auto' : quality,
        'id': txt(entry, ['id']),
        'sid': sid,
        'se': playSeason,
        'ep': playEpisode,
      });
    }
    out.sort((a, b) => _qualityRank(b['quality']!).compareTo(_qualityRank(a['quality']!)));
    return out;
  }

  static int _qualityRank(String value) {
    final n = int.tryParse(RegExp(r'\d+').firstMatch(value)?.group(0) ?? '') ?? 0;
    return n;
  }

  /// ترجمات المصدر [{lang, url}] لأفضل رابط تشغيل (غير موصولة بالمشغّل بعد).
  static Future<List<Map<String, String>>> captions(String id) async {
    final st = await streams(id);
    if (st.isEmpty) return const [];
    final path = _pathOf(id);
    final first = st.firstWhere((item) => (item['id'] ?? '').isNotEmpty, orElse: () => st.first);
    if ((first['id'] ?? '').isEmpty || (first['sid'] ?? '').isEmpty) return const [];
    final root = await _apiGet('/moviebox/captions', {
      'detail_path': path,
      'stream_id': first['id']!,
      'subject_id': first['sid']!,
      'season': first['se'] ?? '0',
      'episode': first['ep'] ?? '0',
    });
    final caps = root['captions'] is List ? root['captions'] as List : const [];
    return [
      for (final c in caps)
        if (c is Map && txt(c, ['url']).startsWith('https://'))
          {'lang': txt(c, ['lang', 'code']), 'code': txt(c, ['code']).toLowerCase(), 'url': txt(c, ['url'])},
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

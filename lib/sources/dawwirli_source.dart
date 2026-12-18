// lib/sources/dawwirli_source.dart — المصدر (ج): واجهات JSON عامة.
import 'src_net.dart';

class _Key {
  final String type; // movie | series | episode
  final String raw;
  final String parent;
  final String ext;
  _Key(this.type, this.raw, {this.parent = '', this.ext = 'mp4'});
  String get kind => type == 'movie' ? 'movie' : 'series';
}

class DawwirliSource {
  static const String prefix = 'daw:';
  static String get _base => SourceConfig.base('c') ?? 'https://premium.dawwirli.watch/';
  static final RegExp _rawRe = RegExp(r'^[A-Za-z0-9_~-]+$');
  static final RegExp _extRe = RegExp(r'^[a-zA-Z0-9]{1,8}$');
  static bool owns(String id) => id.startsWith(prefix);

  static _Key? _key(String id) {
    final p = id.split(':');
    if (p.isEmpty || p[0] != 'daw') return null;
    _Key? k;
    if (p.length == 3 && p[1] == 'series') {
      k = _Key('series', p[2]);
    } else if (p.length == 4 && p[1] == 'movie') {
      k = _Key('movie', p[2], ext: p[3]);
    } else if (p.length == 5 && p[1] == 'episode') {
      k = _Key('episode', p[3], parent: p[2], ext: p[4]);
    }
    if (k == null || !_rawRe.hasMatch(k.raw) || !_extRe.hasMatch(k.ext)) return null;
    if (k.parent.isNotEmpty && !_rawRe.hasMatch(k.parent)) return null;
    return k;
  }

  static Future<Map<String, dynamic>> _get(String path, [Map<String, String> q = const {}]) async {
    final uri = Uri.parse(_base).replace(path: '/$path', queryParameters: q.isEmpty ? null : q);
    final v = await SrcNet.json(uri, timeout: const Duration(seconds: 12));
    return v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
  }

  static String _img(String raw) {
    if (raw.isEmpty) return '';
    final u = Uri.parse(_base).resolve(raw);
    return u.scheme == 'https' ? u.toString() : '';
  }

  static String _clean(String v) => v
      .replaceFirst(RegExp(r'^(?:EAR|SHAM|KH|WIT|SH|AR|EN|TR|HI|KR|FR)\s*[|:-]\s*', caseSensitive: false), '')
      .replaceFirst(RegExp(r'\s*\[MULTI-SUB\]\s*$', caseSensitive: false), '')
      .replaceFirst(RegExp(r'\s+-\s+\d{4}\s*$'), '')
      .trim();

  static Map<String, dynamic>? _item(Map o, {bool seriesHint = false}) {
    final raw = txt(o, ['id', 'stream_id', 'series_id']);
    if (raw.isEmpty) return null;
    final kind = txt(o, ['kind', '_kind']);
    final series = (kind == 'series' || kind == 'movie') ? kind == 'series' : seriesHint;
    final ext = txt(o, ['ext', 'container_extension']);
    final k = _Key(series ? 'series' : 'movie', raw, ext: ext.isEmpty ? 'mp4' : ext);
    if (!_rawRe.hasMatch(raw) || !_extRe.hasMatch(k.ext)) return null;
    final title = _clean(txt(o, ['name', 'title']));
    if (title.isEmpty) return null;
    final y = txt(o, ['year']);
    return mkItem(
      id: series ? 'daw:series:$raw' : 'daw:movie:$raw:${k.ext}',
      name: title,
      kind: series ? 'series' : 'movie',
      logo: _img(txt(o, ['poster', 'icon', 'cover'])),
      backdrop: _img(txt(o, ['backdrop'])),
      plot: txt(o, ['plot', 'description']),
      year: y == '0' ? '' : y,
      rating: parseRating(o),
      tmdbId: txt(o, ['tmdb_id', 'tmdbId', 'themoviedb_id', 'theMovieDbId']),
    );
  }

  static List<Map<String, dynamic>> _items(dynamic a, {bool series = false}) {
    if (a is! List) return const [];
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final e in a) {
      if (e is! Map) continue;
      final it = _item(e, seriesHint: series);
      if (it != null && seen.add('${it['id']}')) out.add(it);
    }
    return out;
  }

  static Future<List<Map<String, dynamic>>> _category(String id, bool series, int page, {String? kind}) async {
    final d = await _get('api/cat', {'id': id, 'kind': kind ?? (series ? 'series' : 'movies'), 'page': '$page'});
    final pages = (d['pages'] as num?)?.toInt() ?? 1 << 30;
    if (page > pages) return const [];
    return _items(d['items'], series: series);
  }

  /// صفحة من باقة/قسم بمعرّفه (للتصفح من شاشة «اكتشف»).
  static Future<List<Map<String, dynamic>>> categoryPage(String id, bool series, int page) => _category(id, series, page);

  static List<String>? _seriesAll;

  static Future<List<String>> _seriesCategory() async {
    final cached = _seriesAll;
    if (cached != null) return cached;
    final rows = (await _get('api/ar/home'))['rows'];
    String id = 'sr-foreign', kind = 'series';
    if (rows is List) {
      for (final r in rows) {
        if (r is Map && r['kind'] == 'series' && '${r['all'] ?? ''}'.isNotEmpty && '${r['all']}' != 'null') {
          id = '${r['all']}';
          final ak = '${r['allKind'] ?? ''}';
          kind = ak.isEmpty ? 'series' : ak;
          break;
        }
      }
    }
    return _seriesAll = [id, kind];
  }

  /// الرئيسية: صفوف الموقع (للاحتياط عند فراغ قوائم المسلسلات).
  static Future<List<Map<String, dynamic>>> _homeItems() async {
    final d = await _get('api/ar/home');
    final out = <Map<String, dynamic>>[..._items(d['hero'])];
    final rows = d['rows'];
    if (rows is List) {
      for (final r in rows) {
        if (r is Map) out.addAll(_items(r['items'], series: r['kind'] == 'series'));
      }
    }
    return out;
  }

  static Future<List<Map<String, dynamic>>> catalog({required bool series, String q = '', int page = 1}) async {
    if (page < 1) return const [];
    if (q.trim().isNotEmpty) {
      if (page != 1) return const []; // نتائج البحث كاملة في طلب واحد
      final d = await _get('api/search', {'q': q.trim(), 'kind': series ? 'series' : 'movie'});
      return _items(d['items'], series: series);
    }
    if (!series) return (await _category('newest', false, page)).where((e) => e['kind'] != 'series').toList();
    final c = await _seriesCategory();
    final found = (await _category(c[0], true, page, kind: c[1])).where((e) => e['kind'] == 'series').toList();
    if (found.isNotEmpty || page != 1) return found;
    final seen = <String>{};
    return (await _homeItems()).where((e) => e['kind'] == 'series' && seen.add('${e['id']}')).toList();
  }

  /// صفوف الأقسام (حتى 8، على دفعات من 3 لعدم إغراق الخدمة).
  static Future<List<Map<String, dynamic>>> shelves({required bool series}) async {
    final d = await _get('api/section', {'id': series ? 'series' : 'movies'});
    final groups = d['groups'];
    final cards = <String, Map>{};
    if (groups is List) {
      for (final g in groups) {
        final cs = g is Map ? g['cards'] : null;
        if (cs is List) {
          for (final c in cs) {
            if (c is Map && '${c['id'] ?? ''}'.isNotEmpty) cards.putIfAbsent('${c['id']}', () => c);
          }
        }
      }
    }
    final list = cards.values.take(8).toList();
    // كل الأقسام دفعة واحدة (كانت 3 دفعات متتالية).
    final res = await Future.wait(list.map((c) async {
      try {
        final items = await _category('${c['id']}', series, 1);
        if (items.isEmpty) return null;
        return <String, dynamic>{'title': '${c['label'] ?? ''}', 'id': '${c['id']}', 'items': items};
      } catch (e) {
        srcLog('c', e);
        return null;
      }
    }));
    return res.whereType<Map<String, dynamic>>().toList();
  }

  static Future<List<Map<String, dynamic>>> seasons(String id) async {
    final k = _key(id);
    if (k == null || k.type != 'series') throw const FormatException('bad id');
    final data = await _get('api/series_info', {'series_id': k.raw});
    final info = data['info'] is Map ? data['info'] as Map : const {};
    final groups = data['episodes'];
    if (groups is! Map) throw const FormatException('no episodes');
    final out = <Map<String, dynamic>>[];
    for (final key in groups.keys) {
      final season = int.tryParse('$key');
      final a = groups[key];
      if (season == null || a is! List) continue;
      final eps = <Map<String, dynamic>>[];
      for (var n = 0; n < a.length; n++) {
        final o = a[n];
        if (o is! Map) continue;
        final raw = txt(o, ['id']);
        final ext = txt(o, ['container_extension']);
        final e = ext.isEmpty ? 'mp4' : ext;
        if (raw.isEmpty || !_rawRe.hasMatch(raw) || !_extRe.hasMatch(e)) continue;
        final meta = o['info'] is Map ? o['info'] as Map : const {};
        final title = _clean(txt(o, ['title']));
        final poster = _img(txt(meta, ['movie_image']));
        final ep = mkItem(
          id: 'daw:episode:${k.raw}:$raw:$e',
          name: title.isEmpty ? 'الحلقة ${n + 1}' : title,
          kind: 'episode',
          logo: poster.isEmpty ? _img(txt(info, ['cover'])) : poster,
          plot: txt(meta, ['plot']),
          rating: parseRating(meta),
          season: season,
          episode: (o['episode_num'] as num?)?.toInt() ?? (n + 1),
          seriesId: id,
        );
        final u = streamUrl(ep['id'] as String);
        if (u != null) {
          ep['primary_url'] = u;
          ep['active_url'] = u;
        }
        eps.add(ep);
      }
      if (eps.isNotEmpty) out.add({'season': season, 'episodes': eps});
    }
    out.sort((a, b) => (a['season'] as int).compareTo(b['season'] as int));
    return out;
  }

  static Future<Map<String, dynamic>> detail(String id) async {
    final k = _key(id);
    if (k == null || k.type == 'episode') throw const FormatException('bad id');
    final data = k.type == 'series'
        ? await _get('api/series_info', {'series_id': k.raw})
        : await _get('api/info', {'id': k.raw});
    final info = data['info'];
    if (info is! Map) throw const FormatException('no info');
    final out = <String, dynamic>{};
    final plot = txt(info, ['plot', 'description']);
    if (plot.isNotEmpty) out['plot'] = plot;
    final y = int.tryParse(RegExp(r'\d{4}').firstMatch(txt(info, ['releasedate', 'releaseDate']))?.group(0) ?? '');
    if (y != null) out['year'] = y;
    final r = parseRating(info);
    if (r != null) out['rating'] = r;
    final cover = _img(txt(info, ['cover_big', 'movie_image', 'cover']));
    if (cover.isNotEmpty) out['logo_url'] = cover;
    final bd = info['backdrop_path'];
    final back = _img(bd is List && bd.isNotEmpty ? '${bd.first}' : '');
    if (back.isNotEmpty) out['backdrop_url'] = back;
    final tr = txt(info, ['youtube_trailer']);
    if (tr.isNotEmpty) out['trailer'] = tr;
    return out;
  }

  /// رابط التشغيل يُبنى دون طلب شبكة (فيلم أو حلقة).
  static String? streamUrl(String id) {
    final k = _key(id);
    if (k == null || k.type == 'series') return null;
    return Uri.parse(_base).replace(path: '/vod', queryParameters: {'kind': k.kind, 'id': k.raw, 'ext': k.ext}).toString();
  }
}

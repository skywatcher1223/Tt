// lib/sources/cinemana_source.dart — المصدر (أ): واجهة JSON.
import 'dart:convert';

import 'src_net.dart';

class CinemanaSource {
  static const String prefix = 'cin:';
  static String get _base => SourceConfig.base('a') ?? 'https://cinemana.shabakaty.cc/api/android/';
  static bool owns(String id) => id.startsWith(prefix);
  static String _raw(String id) => id.substring(prefix.length);

  static String _img(String raw) {
    if (raw.startsWith('https://')) return raw;
    if (raw.startsWith('//')) return 'https:$raw';
    if (raw.isEmpty || raw.startsWith('http://')) return '';
    return 'https://cnth2.shabakaty.cc/${raw.replaceFirst(RegExp(r'^/+'), '')}';
  }

  static Future<dynamic> _get(String path) => SrcNet.json(Uri.parse('$_base$path'));

  static List<Map<String, dynamic>> _array(dynamic v) {
    if (v is List) return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    if (v is Map) {
      for (final k in const ['data', 'result', 'videos', 'items', 'list', 'groups', 'content']) {
        final n = v[k];
        if (n is List || n is Map) return _array(n);
      }
      return [Map<String, dynamic>.from(v)];
    }
    return const [];
  }

  static Map<String, dynamic>? _film(Map<String, dynamic> o, {bool series = false}) {
    final nb = txt(o, ['nb', 'videoId', 'videoID', 'id']);
    if (nb.isEmpty) return null;
    final isSeries = series || txt(o, ['kind', 'videoKind']) == '2';
    final title = txt(o, ['ar_title', 'en_title', 'title', 'name']);
    return mkItem(
      id: '$prefix$nb',
      name: title.isEmpty ? 'عمل $nb' : title,
      kind: isSeries ? 'series' : 'movie',
      logo: _img(txt(o, ['imgMediumThumbObjUrl', 'imgThumbObjUrl', 'imgObjUrl', 'poster'])),
      backdrop: _img(txt(o, ['imgObjUrl', 'imgLargeThumbObjUrl', 'imgMediumThumbObjUrl'])),
      plot: txt(o, ['ar_content', 'ar_description', 'description', 'content', 'en_content']),
      year: txt(o, ['year']),
      rating: parseRating(o),
      lang: txt(o, ['original_language', 'originalLanguage']),
      tmdbId: txt(o, ['tmdbId', 'tmdb_id', 'theMovieDbId', 'themoviedb_id']),
    );
  }

  static List<Map<String, dynamic>> _films(dynamic v, {bool series = false}) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final o in _array(v)) {
      final f = _film(o, series: series);
      if (f != null && seen.add('${f['id']}')) out.add(f);
    }
    return out;
  }

  /// صفحة من الكتالوج (الصفحة 1 = أولى). category = "0" لكل التصنيفات.
  static Future<List<Map<String, dynamic>>> catalog({
    required bool series,
    String q = '',
    int page = 1,
    String category = '0',
  }) async {
    final enc = q.trim().isEmpty ? '-' : Uri.encodeComponent(base64.encode(utf8.encode(q.trim())));
    final path =
        'video/V/2/videoKind/${series ? 2 : 1}/categoryNb/$category/langNb/0/sortParam/desc/itemsPerPage/10/video_title_search/$enc/pageNumber/${page - 1}/enableTranslation/0/level/1';
    final res = await _get(path);
    return _films(res, series: series);
  }

  static Future<List<Map<String, String>>> categories() async {
    final out = <String, Map<String, String>>{};
    for (final o in _array(await _get('categories'))) {
      final id = txt(o, ['nb', 'id', 'categoryNb', 'categoryID']);
      final title = txt(o, ['ar_title', 'ar_name', 'title', 'name', 'en_title', 'en_name']);
      if (id.isEmpty || id == '0' || title.isEmpty) continue;
      out[id] = {'id': id, 'title': title};
    }
    return out.values.toList();
  }

  /// صف لكل تصنيف (أحدث أعماله)؛ تصنيف يفشل يُتجاوز دون أن يمنع بقية الصفوف.
  static Future<List<Map<String, dynamic>>> shelves({required bool series, int max = 8}) async {
    final cats = (await categories()).take(max).toList();
    final res = await Future.wait(cats.map((c) async {
      try {
        final items = await catalog(series: series, category: c['id']!);
        if (items.isEmpty) return null;
        return <String, dynamic>{'title': c['title'], 'id': c['id'], 'items': items};
      } catch (e) {
        srcLog('a', e);
        return null;
      }
    }));
    return res.whereType<Map<String, dynamic>>().toList();
  }

  /// حقول تُدمج في العنصر (وصف، سنة، تقييم، صور، مقطع دعائي).
  static Future<Map<String, dynamic>> detail(String id) async {
    final arr = _array(await _get('allVideoInfo/id/${_raw(id)}'));
    if (arr.isEmpty) throw const FormatException('empty');
    final o = arr.first;
    if (txt(o, ['nb', 'videoId', 'videoID', 'id']).isEmpty) o['nb'] = _raw(id);
    final f = _film(o);
    if (f == null) throw const FormatException('bad');
    final out = <String, dynamic>{};
    for (final k in const ['plot', 'year', 'rating', 'backdrop_url', 'logo_url', 'lang']) {
      final v = f[k];
      if (v != null && '$v'.isNotEmpty) out[k] = v;
    }
    final tr = txt(o, ['trailer', 'trailerUrl', 'trailer_url', 'youtube', 'youtubeUrl', 'youtube_url', 'youtubeTrailer', 'yt']);
    if (tr.isNotEmpty) out['trailer'] = tr;
    return out;
  }

  static Map<String, dynamic>? _episode(Map<String, dynamic> o, int seasonHint, String seriesId) {
    final f = _film(o, series: true);
    if (f == null) return null;
    f['kind'] = 'episode';
    f['season'] = int.tryParse(txt(o, ['season'])) ?? seasonHint;
    f['episode_num'] = int.tryParse(txt(o, ['episodeNummer', 'episodeNumber', 'episode'])) ?? 0;
    f['series_row_id'] = seriesId;
    return f;
  }

  static Future<List<Map<String, dynamic>>> seasons(String id) async {
    final v = await _get('videoSeason/id/${_raw(id)}');
    final out = <Map<String, dynamic>>[];
    if (v is Map) {
      for (final k in v.keys) {
        final n = int.tryParse('$k');
        if (n == null) continue;
        final eps = <Map<String, dynamic>>[];
        for (final o in _array(v[k])) {
          final e = _episode(o, n, id);
          if (e != null) eps.add(e);
        }
        eps.sort((a, b) => (a['episode_num'] as int).compareTo(b['episode_num'] as int));
        if (eps.isNotEmpty) out.add({'season': n, 'episodes': eps});
      }
    }
    if (out.isEmpty) {
      // قائمة حلقات مسطّحة: نجمعها حسب الموسم.
      final by = <int, List<Map<String, dynamic>>>{};
      for (final o in _array(v)) {
        final e = _episode(o, 1, id);
        if (e != null) (by[e['season'] as int] ??= []).add(e);
      }
      for (final n in by.keys) {
        by[n]!.sort((a, b) => (a['episode_num'] as int).compareTo(b['episode_num'] as int));
        out.add({'season': n, 'episodes': by[n]});
      }
    }
    out.sort((a, b) => (a['season'] as int).compareTo(b['season'] as int));
    return out;
  }

  static Future<List<Map<String, String>>> streams(String id) async {
    final out = <Map<String, String>>[];
    for (final o in _array(await _get('transcoddedFiles/id/${_raw(id)}'))) {
      final u = txt(o, ['videoUrl', 'url']);
      if (!u.startsWith('https://')) continue;
      out.add({'url': u, 'quality': txt(o, ['resolution', 'quality'])});
    }
    return out;
  }
}

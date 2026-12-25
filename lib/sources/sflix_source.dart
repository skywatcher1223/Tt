// lib/sources/sflix_source.dart — تكامل SFlix عبر واجهة H5.
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'src_net.dart';

class SflixSource {
  static const String prefix = 'sflix:';
  static const String _site = 'https://sflix.film';
  static const String _defaultApi = 'https://h5-api.aoneroom.com/wefeed-h5api-bff';
  static const String _ua = 'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 Chrome/124.0 Mobile Safari/537.36';
  static final http.Client _client = http.Client();
  static String? _token;
  static Future<void>? _initTask;
  static DateTime? _blockedUntil; // بعد HTTP 429 نوقف الطلبات مؤقتاً (كما في أداة الاختبار)

  static String get _api => (SourceConfig.base('e') ?? _defaultApi).replaceFirst(RegExp(r'/+$'), '');
  static bool owns(String id) => id.startsWith(prefix);
  static String _raw(String id) => id.substring(prefix.length);

  static Future<void> _init() async {
    if ((_token ?? '').isNotEmpty) return;
    final uri = Uri.parse('$_api/country-code');
    final response = await _client.get(uri, headers: _headers()).timeout(const Duration(seconds: 12));
    _guard429(response, uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException('SFlix init HTTP ${response.statusCode}', uri);
    }
    for (final cookie in response.headers['set-cookie']?.split(RegExp(r',(?=[^;]+=)')) ?? const <String>[]) {
      final m = RegExp(r'(?:^|;\s*)token=([^;]+)').firstMatch(cookie);
      if (m != null) {
        _token = m.group(1);
        break;
      }
    }
    // بعض إصدارات الواجهة تعيد الرمز داخل JSON بدلاً من Set-Cookie.
    if ((_token ?? '').isEmpty) {
      try {
        final body = jsonDecode(utf8.decode(response.bodyBytes));
        if (body is Map) _token = txt(body, ['token', 'access_token']);
      } catch (_) {}
    }
  }

  static Map<String, String> _headers({bool json = false, String? referer}) {
    final headers = <String, String>{
      'Accept': 'application/json, text/plain, */*',
      'Origin': _site,
      'Referer': '$_site/',
      'X-Request-Lang': 'en',
      'X-Source': 'null',
      'X-Client-Info': jsonEncode(<String, String>{'timezone': 'Asia/Jakarta'}),
      'User-Agent': _ua,
    };
    if (referer != null) headers['Referer'] = referer;
    if (json) headers['Content-Type'] = 'application/json';
    final token = _token;
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
      headers['Cookie'] = 'token=$token; sflix_token=%22$token%22; sflix_i18n_lang=en';
    }
    return headers;
  }

  static void _guard429(http.Response response, Uri uri) {
    if (response.statusCode != 429) return;
    final retry = int.tryParse(response.headers['retry-after'] ?? '') ?? 60;
    _blockedUntil = DateTime.now().add(Duration(seconds: retry.clamp(10, 600)));
    throw http.ClientException('SFlix HTTP 429 (rate limited)', uri);
  }

  static Future<dynamic> _request(String path, {Map<String, String>? query, Map<String, dynamic>? body, String? referer}) async {
    final blocked = _blockedUntil;
    if (blocked != null) {
      if (DateTime.now().isBefore(blocked)) throw http.ClientException('SFlix paused after HTTP 429', Uri.parse('$_api$path'));
      _blockedUntil = null;
    }
    if ((_token ?? '').isEmpty) {
      _initTask ??= _init().whenComplete(() => _initTask = null);
      await _initTask;
    }
    final uri = Uri.parse('$_api$path').replace(queryParameters: query);
    final response = body == null
        ? await _client.get(uri, headers: _headers(referer: referer)).timeout(const Duration(seconds: 15))
        : await _client.post(uri, headers: _headers(json: true, referer: referer), body: jsonEncode(body)).timeout(const Duration(seconds: 15));
    _guard429(response, uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw http.ClientException('SFlix HTTP ${response.statusCode}', uri);
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
    if (decoded is Map && (decoded['success'] == false || decoded['code'] == 401)) {
      _token = null;
      throw const FormatException('SFlix rejected the session');
    }
    return decoded;
  }

  static Map<String, dynamic> _map(dynamic value) => value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  static List<Map<String, dynamic>> _items(dynamic value) {
    if (value is List) return value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    if (value is Map) {
      for (final key in const ['items', 'list', 'results', 'subjects']) {
        if (value[key] is List) return _items(value[key]);
      }
    }
    return const [];
  }

  static String _image(dynamic value) {
    final raw = (value is Map ? txt(value, ['url', 'path']) : '$value').trim();
    if (raw.startsWith('https://')) return raw;
    if (raw.startsWith('//')) return 'https:$raw';
    if (raw.startsWith('/')) return '$_site$raw';
    return '';
  }

  static Map<String, dynamic>? _item(Map<String, dynamic> raw) {
    final path = txt(raw, ['detailPath', 'detail_path', 'path']);
    final title = txt(raw, ['title', 'name', 'subjectName']);
    if (path.isEmpty || title.isEmpty) return null;
    final type = txt(raw, ['subjectType', 'subject_type']);
    final kind = type == '1' || type.toLowerCase() == 'movie' ? 'movie' : 'series';
    final cover = _image(raw['cover'] ?? raw['poster'] ?? raw['image']);
    final item = mkItem(
      id: '$prefix$path',
      name: cleanTitle(title),
      kind: kind,
      logo: cover,
      backdrop: _image(raw['stills'] ?? raw['backdrop'] ?? raw['cover']),
      plot: txt(raw, ['description', 'overview', 'plot']),
      year: txt(raw, ['releaseDate', 'release_date', 'year']),
      rating: parseRating(raw),
    );
    final tmdb = txt(raw, ['tmdbId', 'tmdb_id', 'theMovieDbId']);
    if (tmdb.isNotEmpty) item['tmdb_id'] = tmdb;
    item['_s'] = 'e';
    return item;
  }

  static Future<List<Map<String, dynamic>>> catalog({required bool series, String q = '', int page = 1}) async {
    final result = await _request('/subject/search', body: <String, dynamic>{
      'keyword': q.trim(),
      'page': '$page',
      'perPage': 20,
      'subjectType': 0,
    });
    final root = _map(result);
    final data = _map(root['data']);
    final rawItems = _items(data['items'] ?? data['results'] ?? root['items']);
    final out = <Map<String, dynamic>>[];
    for (final raw in rawItems) {
      final type = txt(raw, ['subjectType', 'subject_type']);
      final isMovie = type == '1' || type.toLowerCase() == 'movie';
      if ((series && isMovie) || (!series && !isMovie)) continue;
      final item = _item(raw);
      if (item != null) out.add(item);
    }
    return out;
  }

  static final Map<String, List<Object>> _detailCache = <String, List<Object>>{}; // path -> [انتهاء، البيانات]

  static Future<Map<String, dynamic>> _detailRoot(String id) async {
    final path = _raw(id).split('#').first;
    final hit = _detailCache[path];
    if (hit != null && (hit[0] as int) > DateTime.now().millisecondsSinceEpoch) return hit[1] as Map<String, dynamic>;
    final result = await _request('/detail', query: {'detailPath': path});
    final root = _map(result);
    final data = _map(root['data'] ?? root);
    if (_map(data['subject']).isNotEmpty) {
      if (_detailCache.length >= 30) _detailCache.remove(_detailCache.keys.first);
      _detailCache[path] = <Object>[DateTime.now().millisecondsSinceEpoch + 180000, data];
    }
    return data;
  }

  static Future<Map<String, dynamic>> detail(String id) async {
    final data = await _detailRoot(id);
    final subject = _map(data['subject']);
    final out = <String, dynamic>{};
    final plot = txt(subject, ['description', 'overview', 'plot']);
    final year = txt(subject, ['releaseDate', 'release_date', 'year']);
    final rating = parseRating(subject);
    final poster = _image(subject['cover'] ?? subject['poster'] ?? subject['image']);
    final backdrop = _image(subject['stills'] ?? subject['backdrop']);
    if (plot.isNotEmpty) out['plot'] = plot;
    if (year.isNotEmpty) out['year'] = int.tryParse(RegExp(r'\d{4}').firstMatch(year)?.group(0) ?? '') ?? year;
    if (rating != null) out['rating'] = rating;
    if (poster.isNotEmpty) out['logo_url'] = poster;
    if (backdrop.isNotEmpty) out['backdrop_url'] = backdrop;
    final tmdb = txt(subject, ['tmdbId', 'tmdb_id', 'theMovieDbId']);
    if (tmdb.isNotEmpty) out['tmdb_id'] = tmdb;
    return out;
  }

  /// Referer صفحة التشغيل كما يرسله موقع SFlix؛ بدونه يرفض السيرفر/الشبكة الرابط.
  static String _playReferer(String path, String subjectId, bool isSeries) {
    final media = isSeries ? 'series' : 'movies';
    final type = isSeries ? '/tv/detail' : '/movie/detail';
    return '$_site/spa/videoPlayPage/$media/$path?id=$subjectId&type=$type&lang=en';
  }

  /// ترويسات Referer/User-Agent بأسلوب Kodi (تلحق بالرابط ويفهمها المشغّل).
  static String _suffix(String referer) => '|Referer=${Uri.encodeComponent(referer)}&User-Agent=${Uri.encodeComponent(_ua)}';

  static final Map<String, List<Object>> _streamCache = <String, List<Object>>{}; // id -> [انتهاء، الروابط]
  static final Map<String, Future<List<Map<String, String>>>> _streamInflight = <String, Future<List<Map<String, String>>>>{};

  static Future<List<Map<String, String>>> _playStreams(String id, {int season = 0, int episode = 0}) async {
    final path = _raw(id).split('#').first;
    final data = await _detailRoot(id);
    final subject = _map(data['subject']);
    final subjectId = txt(subject, ['subjectId', 'id']);
    if (subjectId.isEmpty) return const [];
    final isSeries = txt(subject, ['subjectType', 'subject_type']) != '1';
    final referer = _playReferer(path, subjectId, isSeries);
    final result = await _request('/subject/play', query: {
      'subjectId': subjectId,
      'se': '$season',
      'ep': '$episode',
      'detailPath': path,
    }, referer: referer);
    final root = _map(result);
    final playData = _map(root['data']);
    final streams = [..._items(playData['streams'] ?? root['streams']), ..._items(playData['hls'])];
    final out = <Map<String, String>>[];
    for (final stream in streams) {
      final url = txt(stream, ['url', 'link']);
      if (!url.startsWith('http') || out.any((x) => (x['url'] ?? '').startsWith(url))) continue;
      final resolution = txt(stream, ['resolutions', 'resolution', 'quality', 'format']);
      out.add({
        'url': url + _suffix(referer),
        'quality': resolution,
        'id': txt(stream, ['id']),
        'sid': subjectId,
        'path': path,
        'se': '$season',
        'ep': '$episode',
      });
    }
    return out;
  }

  /// روابط التشغيل [{url, quality}]: الرابط يحمل Referer/User-Agent. كاش دقيقتان + دمج الطلبات المتطابقة.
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
    // معرف الحلقة: sflix:detail-path#seasonxepisode
    final raw = _raw(id);
    final match = RegExp(r'^(.*)#([1-9]\d*)x([1-9]\d*)$').firstMatch(raw);
    if (match == null) return _playStreams(id);
    final seriesId = '$prefix${match.group(1)}';
    return _playStreams(seriesId, season: int.parse(match.group(2)!), episode: int.parse(match.group(3)!));
  }

  // ───────── الترجمات ─────────

  /// يبحث بشكل متداخل عن روابط ترجمة (srt / vtt) في أي استجابة، كما تفعل أداة الاختبار.
  static void _walkSubs(dynamic obj, Map<String, Map<String, String>> found) {
    if (obj is Map) {
      final url = txt(obj, ['url', 'subtitleUrl', 'fileUrl', 'downloadUrl']);
      if (url.startsWith('https://')) {
        final path = (Uri.tryParse(url)?.path ?? '').toLowerCase();
        if (path.endsWith('.srt') || path.endsWith('.vtt') || path.contains('subtitle')) {
          found[url] = {
            'lang': txt(obj, ['lanName', 'language', 'lang', 'name']),
            'code': txt(obj, ['lan', 'languageCode', 'lang', 'language']).toLowerCase(),
            'url': url,
          };
        }
      }
      for (final v in obj.values) {
        _walkSubs(v, found);
      }
    } else if (obj is List) {
      for (final v in obj) {
        _walkSubs(v, found);
      }
    }
  }

  /// ترجمات العمل [{lang, code, url}] لأفضل رابط تشغيل.
  static Future<List<Map<String, String>>> captions(String id) async {
    final st = await streams(id);
    if (st.isEmpty) return const [];
    final first = st.firstWhere((s) => (s['id'] ?? '').isNotEmpty, orElse: () => st.first);
    if ((first['id'] ?? '').isEmpty) return const [];
    final path = first['path'] ?? _raw(id).split('#').first;
    final sid = first['sid'] ?? '';
    final subject = _map(_map(await _detailRoot(id))['subject']);
    final isSeries = txt(subject, ['subjectType', 'subject_type']) != '1';
    final root = await _request('/subject/caption', query: {
      'format': 'MP4',
      'id': first['id']!,
      'subjectId': sid,
      'detailPath': path,
    }, referer: _playReferer(path, sid, isSeries));
    final found = <String, Map<String, String>>{};
    _walkSubs(root, found);
    return found.values.toList();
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

  /// ترويسة تحميل ملف الترجمة (الأداة تستعمل Referer الموقع الرئيسي).
  static Map<String, String> get captionHeaders => <String, String>{'Referer': '$_site/', 'User-Agent': _ua};

  static Future<List<Map<String, dynamic>>> seasons(String id) async {
    final data = await _detailRoot(id);
    final subject = _map(data['subject']);
    final rawSeasons = subject['seasons'] ?? data['seasons'];
    final seasons = _items(rawSeasons);
    final out = <Map<String, dynamic>>[];
    // شكل الواجهة الفعلي: resource.seasons = [{se, maxEp, allEp}] (نفس خلفية MovieBox).
    final resSeasons = _items(_map(data['resource'])['seasons']);
    if (seasons.isEmpty && resSeasons.isNotEmpty) {
      final path = _raw(id).split('#').first;
      for (final r in resSeasons) {
        final se = int.tryParse(txt(r, ['se', 'season'])) ?? 0;
        if (se < 1) continue;
        final eps = <int>[];
        final all = txt(r, ['allEp']);
        if (all.isNotEmpty) {
          for (final x in all.split(',')) {
            final n = int.tryParse(x.trim());
            if (n != null && n > 0) eps.add(n);
          }
        } else {
          final last = (int.tryParse(txt(r, ['maxEp'])) ?? 0).clamp(0, 500);
          for (var n = 1; n <= last; n++) {
            eps.add(n);
          }
        }
        if (eps.isEmpty) continue;
        out.add({
          'season': se,
          'episodes': [
            for (final n in eps)
              () {
                final ep = mkItem(
                  id: '$prefix$path#${se}x$n',
                  name: 'الحلقة $n',
                  kind: 'episode',
                  logo: _image(subject['cover']),
                  season: se,
                  episode: n,
                  seriesId: id,
                  seriesName: txt(subject, ['title', 'name']),
                );
                ep['_s'] = 'e';
                return ep;
              }(),
          ],
        });
      }
      out.sort((a, b) => (a['season'] as int).compareTo(b['season'] as int));
      return out;
    }
    for (final seasonData in seasons) {
      final seasonNo = int.tryParse(txt(seasonData, ['se', 'season', 'seasonNumber', 'number'])) ?? 1;
      final rawEpisodes = _items(seasonData['episodes'] ?? seasonData['items']);
      final eps = <Map<String, dynamic>>[];
      for (final rawEpisode in rawEpisodes) {
        final episodeNo = int.tryParse(txt(rawEpisode, ['ep', 'episode', 'episodeNumber', 'number'])) ?? 0;
        final title = txt(rawEpisode, ['title', 'name']);
        if (episodeNo <= 0) continue;
        final ep = mkItem(
          id: '$prefix${_raw(id)}#${seasonNo}x$episodeNo',
          name: title.isEmpty ? 'الحلقة $episodeNo' : title,
          kind: 'episode',
          logo: _image(rawEpisode['still'] ?? subject['cover']),
          season: seasonNo,
          episode: episodeNo,
          seriesId: id,
          seriesName: txt(subject, ['title', 'name']),
        );
        ep['_s'] = 'e';
        eps.add(ep);
      }
      if (eps.isNotEmpty) out.add({'season': seasonNo, 'episodes': eps});
    }
    return out;
  }
}

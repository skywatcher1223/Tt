// lib/sources/streamflix_source.dart
// StreamFlix VOD source adapter. Registration in vod_sources.dart is separate.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'src_net.dart';

class StreamFlixSource {
  static const String prefix = 'streamflix:';
  static const String _defaultApi = 'https://api.streamflix.app';
  static String get _api =>
      (SourceConfig.base('h') ?? _defaultApi).replaceFirst(RegExp(r'/+$'), '');
  static const String _firebase =
      'https://chilflix-410be-default-rtdb.asia-southeast1.firebasedatabase.app';
  static const String _ua =
      'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 Chrome/124.0 Mobile Safari/537.36';
  static const List<String> _fallbackServers = <String>[
    'https://s1.streamflixserver.site',
    'https://s2.streamflixserver.site',
    'https://s3.streamflixserver.site',
  ];

  static Map<String, dynamic>? _catalogRoot;
  static List<dynamic> _catalogItems = <dynamic>[];
  static Map<String, dynamic>? _serverConfig;
  static DateTime? _catalogUntil;
  static DateTime? _configUntil;
  static Future<void>? _catalogTask;
  static Future<void>? _configTask;
  static final Map<String, Map<String, dynamic>> _byKey = {};
  static final Map<String, List<Object>> _seasonCache = {};
  static final Map<String, List<Object>> _streamCache = {};
  static final Map<String, Future<List<Map<String, String>>>> _streamJobs = {};

  static bool owns(String id) => id.startsWith(prefix);
  static String _raw(String id) => id.substring(prefix.length);
  static Map<String, dynamic> _map(dynamic value) => value is Map
      ? Map<String, dynamic>.from(value)
      : <String, dynamic>{};

  static List<dynamic> _list(dynamic value) {
    if (value is List) return value;
    if (value is Map) {
      return value.entries
          .where((e) => e.value != null)
          .map((e) => e.value is Map
              ? <String, dynamic>{..._map(e.value), 'key': _text(_map(e.value), const ['key', 'id']).isEmpty ? e.key : _text(_map(e.value), const ['key', 'id'])}
              : <String, dynamic>{'key': e.key, 'value': e.value})
          .toList();
    }
    return const [];
  }

  static dynamic _first(Map value, List<String> keys) {
    for (final key in keys) {
      final v = value[key];
      if (v != null && '$v'.trim().isNotEmpty && '$v' != 'null') return v;
    }
    return null;
  }

  static String _imageFrom(Map raw, List<String> keys) {
    final value = _first(raw, keys);
    if (value is Map) {
      return _image(_first(_map(value), const ['url', 'src', 'original', 'large', 'medium', 'path']));
    }
    if (value is List) {
      for (final candidate in value) {
        final found = candidate is Map
            ? _image(_first(_map(candidate), const ['url', 'src', 'original', 'large', 'medium', 'path']))
            : _image(candidate);
        if (found.isNotEmpty) return found;
      }
      return '';
    }
    return _image(value);
  }

  static List<dynamic> _flattenCatalog(dynamic node, [String parentKey = '']) {
    if (node is List) {
      return [for (final value in node) ..._flattenCatalog(value, parentKey)];
    }
    if (node is! Map) return const [];
    final map = _map(node);
    final hasTitle = _text(map, const ['moviename', 'movieName', 'name', 'title']).isNotEmpty;
    final hasId = _text(map, const ['moviekey', 'key', 'id']).isNotEmpty;
    if (hasTitle && hasId) {
      final out = <String, dynamic>{...map};
      if (parentKey.toLowerCase().contains('series') || parentKey.toLowerCase() == 'tv' || parentKey.toLowerCase() == 'shows') {
        out.putIfAbsent('isTV', () => true);
      }
      return [out];
    }
    final out = <dynamic>[];
    for (final entry in map.entries) {
      out.addAll(_flattenCatalog(entry.value, entry.key));
    }
    return out;
  }

  static String _text(Map? value, List<String> keys) => txt(value, keys);

  static Uri _firebaseUri(String path) => Uri.parse('$_firebase$path');

  static Future<dynamic> _getJson(Uri uri,
      {Duration timeout = const Duration(seconds: 15)}) {
    return SrcNet.json(uri, timeout: timeout);
  }

  static Future<void> _loadCatalog({bool fresh = false}) async {
    if (!fresh && _catalogRoot != null &&
        (_catalogUntil?.isAfter(DateTime.now()) ?? false)) return;
    _catalogTask ??= () async {
      try {
        final decoded = await _getJson(Uri.parse('$_api/data.json'));
        final data = _map(decoded);
        _catalogRoot = data;
        dynamic collection = decoded is List
            ? decoded
            : _first(data, const ['data', 'movies', 'series', 'contents', 'items', 'catalog', 'results']);
        if (collection is Map) {
          final nested = _first(_map(collection), const ['items', 'results', 'movies', 'contents', 'data']);
          if (nested != null) collection = nested;
        }
        _catalogItems = _flattenCatalog(collection);
        _byKey.clear();
        for (final value in _catalogItems) {
          final item = _map(value);
          final key = _text(item, const ['moviekey', 'key', 'id']);
          if (key.isNotEmpty) _byKey[key] = item;
        }
        _catalogUntil = DateTime.now().add(const Duration(minutes: 10));
      } finally {
        _catalogTask = null;
      }
    }();
    await _catalogTask;
  }

  static Future<void> _loadConfig({bool fresh = false}) async {
    if (!fresh && _serverConfig != null &&
        (_configUntil?.isAfter(DateTime.now()) ?? false)) return;
    _configTask ??= () async {
      try {
        // لكل ملف إعدادات سيرفرات مختلفة، فنقرأ الاثنين.
        final configs = await Future.wait(
          const ['config-streamflix2.json', 'config-streamflixapp.json'].map((name) async {
            try {
              return _map(await _getJson(Uri.parse('$_api/config/$name')));
            } catch (e) {
              srcLog('streamflix-config', e);
              return <String, dynamic>{};
            }
          }),
        );
        final ok = configs.any((c) => c.isNotEmpty);
        _serverConfig = <String, dynamic>{'all': configs};
        _configUntil = DateTime.now().add(Duration(minutes: ok ? 30 : 2));
      } finally {
        _configTask = null;
      }
    }();
    await _configTask;
  }

  /// السيرفرات المرشحة بالترتيب: أول اثنين من كل ملف إعدادات.
  static List<String> _serversFor({required bool series}) {
    final out = <String>[];
    for (final c in (_serverConfig?['all'] as List? ?? const [])) {
      final config = _map(c);
      final value = config[series ? 'tv' : 'movies'];
      final list = value is List ? value : <dynamic>[if (value != null) value];
      var taken = 0;
      for (final server in list) {
        final url = '$server'.trim();
        final uri = Uri.tryParse(url);
        if (uri == null || !uri.hasAuthority || !(uri.scheme == 'https' || uri.scheme == 'http')) continue;
        if (!out.contains(url)) out.add(url);
        if (++taken == 2) break;
      }
    }
    if (out.isEmpty) out.add(SourceConfig.base('h') ?? _fallbackServers.first);
    return out;
  }

  static String _resolveLink(String raw, String server) {
    final link = raw.trim();
    if (link.isEmpty) return '';
    final uri = Uri.tryParse(link);
    if (uri != null && uri.hasAuthority &&
        (uri.scheme == 'https' || uri.scheme == 'http')) return link;
    // نلصق المسار بعد عنوان السيرفر كاملاً حتى لا يضيع /file/streamflix/.
    final joined = Uri.tryParse(
        '${server.replaceFirst(RegExp(r'/+$'), '')}/${link.replaceFirst(RegExp(r'^/+'), '')}');
    if (joined == null || !joined.hasAuthority) return '';
    return (joined.scheme == 'https' || joined.scheme == 'http') ? joined.toString() : '';
  }

  static String _image(dynamic value) {
    var raw = value == null ? '' : value.toString().trim();
    if (raw.isEmpty || raw == 'null' || raw == 'undefined') return '';
    if (raw.startsWith('//')) raw = 'https:$raw';
    // بعض نسخ الكتالوج تخزن مسار TMDB بدلاً من رابط كامل.
    if (raw.startsWith('/')) raw = 'https://image.tmdb.org/t/p/w500$raw';
    if (raw.startsWith('https://') || raw.startsWith('http://')) return raw;
    // اسم ملف TMDB دون "/" في أوله، مثل abc123.jpg
    if (RegExp(r'^[A-Za-z0-9_-]+\.(jpe?g|png|webp)$', caseSensitive: false).hasMatch(raw)) {
      return 'https://image.tmdb.org/t/p/w500/$raw';
    }
    return '';
  }

  static bool _isTv(Map raw) {
    final flag = _text(raw, const ['isTV', 'istv', 'is_tv', 'tv', 'type', 'kind', 'contentType', 'content_type']).toLowerCase();
    return raw['isTV'] == true || raw['isTV'] == 1 ||
        flag == 'true' || flag == '1' || flag == '2' || flag == 'tv' ||
        flag == 'series' || flag == 'show' || flag == 'shows' || flag == 'serial' || flag == 'tvshow';
  }

  static Map<String, dynamic>? _toItem(Map<String, dynamic> raw) {
    final key = _text(raw, const ['moviekey', 'key', 'id']);
    final title = _text(raw, const ['moviename', 'name', 'title']);
    if (key.isEmpty || title.isEmpty) return null;
    final item = mkItem(
      id: '$prefix$key',
      name: cleanTitle(title),
      kind: _isTv(raw) ? 'series' : 'movie',
      logo: _imageFrom(raw, const ['movieimage', 'movieImage', 'movie_image', 'movie_image_url', 'movieposter', 'moviePoster', 'poster_hd', 'poster_url', 'posterUrl', 'poster_path', 'posterPath', 'tmdb_poster_path', 'poster', 'image', 'imageUrl', 'image_url', 'cover', 'coverUrl', 'thumbnail', 'thumbnailUrl', 'thumb']),
      backdrop: _imageFrom(raw, const ['backdrop', 'backdrop_hd', 'backdropUrl', 'backdrop_url', 'backdropPath', 'moviebanner', 'movieBanner', 'banner', 'bannerUrl', 'wallpaper', 'movieimage', 'movieImage', 'poster']),
      plot: _text(raw, const ['moviedesc', 'description', 'overview', 'plot']),
      year: _text(raw, const ['movieyear', 'year']),
      rating: parseRating(raw),
      tmdbId: _text(raw, const ['tmdb', 'tmdb_id', 'tmdbId', 'tmdbID', 'theMovieDbId', 'themoviedb_id']),
    );
    item['_s'] = 'h';
    item['_streamflix_key'] = key;
    // تشخيص مؤقت: يظهر فقط للعناصر التي بقيت بلا صورة
    if ('${item['logo_url'] ?? ''}'.isEmpty) {
      srcLog('streamflix-poster', 'keys=${raw.keys.toList()} poster=${raw['movieposter']}');
    }
    final category = _text(raw, const ['category', 'categoryName', 'category_name', 'genre', 'genres', 'moviecategory', 'movieCategory', 'movieinfo']);
    if (category.isNotEmpty) {
      item['category'] = category;
      // صفحة التفاصيل تفصل التصنيفات بالفاصلة.
      item['genres'] = category.replaceAll('/', ', ');
    }
    // التقييم في StreamFlix من 5، والتطبيق يعرضه من 10.
    final stars = double.tryParse(_text(raw, const ['movierating']));
    if (stars != null && stars > 0 && stars <= 5) item['rating'] = double.parse((stars * 2).toStringAsFixed(1));
    final duration = _text(raw, const ['movieduration']);
    final hours = RegExp(r'(\d+)\s*h').firstMatch(duration)?.group(1);
    final mins = RegExp(r'(\d+)\s*m').firstMatch(duration)?.group(1);
    final runtime = (int.tryParse(hours ?? '') ?? 0) * 60 + (int.tryParse(mins ?? '') ?? 0);
    if (runtime > 0) item['runtime'] = runtime;
    final language = _text(raw, const ['movietype']);
    if (language.isNotEmpty) item['lang'] = language;
    final views = int.tryParse(_text(raw, const ['movieviews']));
    if (views != null) item['views'] = views;
    final trailer = _text(raw, const ['movietrailer']);
    if (RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(trailer)) {
      item['trailers'] = <Map<String, dynamic>>[
        <String, dynamic>{'name': 'Trailer', 'key': trailer, 'url': 'https://www.youtube.com/watch?v=$trailer'},
      ];
    }
    return item;
  }

  static Future<List<Map<String, dynamic>>> catalog({
    required bool series,
    String q = '',
    int page = 1,
    String category = '',
  }) async {
    if (!SourceConfig.on('h')) return const [];
    await _loadCatalog();
    final needle = q.trim().toLowerCase();
    final all = <Map<String, dynamic>>[];
    for (final value in _catalogItems) {
      final raw = _map(value);
      if (_isTv(raw) != series) continue;
      final title = _text(raw, const ['moviename', 'movieName', 'name', 'title']);
      if (needle.isNotEmpty && !title.toLowerCase().contains(needle)) continue;
      final item = _toItem(raw);
      if (item != null) {
        if (category.isNotEmpty && !'${item['category'] ?? ''}'.toLowerCase().contains(category.toLowerCase())) continue;
        all.add(item);
      }
    }
    const perPage = 30;
    final start = ((page < 1 ? 1 : page) - 1) * perPage;
    if (start >= all.length) return const [];
    return all.skip(start).take(perPage).toList();
  }

  /// تصنيفات StreamFlix المستخرجة من بيانات المصدر نفسها، دون توليد عناوين خارج كتالوجه.
  static Future<List<Map<String, dynamic>>> shelves({required bool series, int max = 12}) async {
    if (!SourceConfig.on('h')) return const [];
    await _loadCatalog();
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final rawValue in _catalogItems) {
      final raw = _map(rawValue);
      if (_isTv(raw) != series) continue;
      final item = _toItem(raw);
      if (item == null) continue;
      final rawCategory = _first(raw, const ['categories', 'genres', 'genre', 'category', 'categoryName', 'category_name', 'moviecategory', 'movieCategory', 'movieinfo']);
      final names = <String>[];
      if (rawCategory is List) {
        for (final value in rawCategory) {
          if (value is Map) {
            final name = _text(_map(value), const ['name', 'title', 'category', 'genre']);
            if (name.isNotEmpty) names.add(name);
          } else if ('$value'.trim().isNotEmpty) names.add('$value'.trim());
        }
      } else if (rawCategory is Map) {
        for (final value in rawCategory.values) {
          final name = value is Map ? _text(_map(value), const ['name', 'title', 'category', 'genre']) : '$value'.trim();
          if (name.isNotEmpty && name != 'null') names.add(name);
        }
      } else if (rawCategory != null) {
        names.addAll('$rawCategory'.split(RegExp(r'[,|/]')).map((e) => e.trim()).where((e) => e.isNotEmpty));
      }
      if (names.isEmpty) names.add('أضيف حديثًا');
      for (final name in names.toSet()) {
        final bucket = grouped.putIfAbsent(name, () => <Map<String, dynamic>>[]);
        if (!bucket.any((x) => x['id'] == item['id'])) bucket.add(item);
      }
    }
    final out = <Map<String, dynamic>>[];
    for (final entry in grouped.entries.take(max)) {
      if (entry.value.isEmpty) continue;
      out.add(<String, dynamic>{'title': entry.key, 'id': '', 'items': entry.value, '_s': 'h'});
    }
    return out;
  }

  static Future<Map<String, dynamic>> detail(String id) async {
    if (!SourceConfig.on('h')) return <String, dynamic>{};
    final key = _raw(id).split('#').first;
    await _loadCatalog();
    final raw = _byKey[key];
    if (raw == null) return <String, dynamic>{};
    final item = _toItem(raw);
    if (item == null) return <String, dynamic>{};
    return <String, dynamic>{
      if (item['plot'] != null) 'plot': item['plot'],
      if (item['year'] != null) 'year': item['year'],
      if (item['rating'] != null) 'rating': item['rating'],
      if ('${item['logo_url'] ?? ''}'.isNotEmpty) 'logo_url': item['logo_url'],
      if ('${item['backdrop_url'] ?? ''}'.isNotEmpty) 'backdrop_url': item['backdrop_url'],
      if (item['tmdb_id'] != null) 'tmdb_id': item['tmdb_id'],
      for (final k in const ['genres', 'runtime', 'lang', 'views', 'trailers'])
        if (item[k] != null) k: item[k],
    };
  }

  /// آخر خطأ من Firebase، للتشخيص المؤقت.
  static String lastError = '';

  /// قراءة مسار من Firebase: نجرب REST أولاً ثم WebSocket إن رُفض أو رجع فارغاً.
  static Future<dynamic> _firebaseGet(String path) async {
    try {
      final data = await _getJson(_firebaseUri('/$path.json'));
      if (data != null) return data;
    } catch (e) {
      lastError = 'rest: $e';
      srcLog('streamflix-rest', e);
    }
    try {
      return await _socketGet(path);
    } catch (e) {
      lastError = 'socket: $e';
      srcLog('streamflix-socket', e);
      return null;
    }
  }

  static Future<dynamic> _socketGet(String path, [String? redirect]) async {
    final original = Uri.parse(_firebase).host;
    final host = redirect ?? original;
    final ws = await WebSocket.connect(
      'wss://$host/.ws?v=5&ns=${original.split('.').first}',
      headers: <String, dynamic>{'User-Agent': _ua},
    ).timeout(const Duration(seconds: 10));
    final done = Completer<dynamic>();
    final buffer = StringBuffer();
    var framesLeft = 0;
    dynamic result;

    void handle(String text) {
      final msg = _map(jsonDecode(text));
      final d = _map(msg['d']);
      if (msg['t'] == 'c') {
        if (d['t'] == 'h') {
          // نرسل الطلب بعد ترحيب السيرفر.
          ws.add(jsonEncode(<String, dynamic>{
            't': 'd',
            'd': <String, dynamic>{
              'r': 1,
              'a': 'q',
              'b': <String, dynamic>{'p': '/$path', 'h': ''},
            },
          }));
        } else if (d['t'] == 'r' && redirect == null && !done.isCompleted) {
          done.complete(_socketGet(path, '${d['d']}'));
        }
        return;
      }
      if (msg['t'] != 'd') return;
      final body = _map(d['b']);
      if (d['a'] == 'd') {
        // قد يصل المسار كاملاً أو على شكل أجزاء فرعية.
        final p = '${body['p']}'.replaceAll(RegExp(r'^/+|/+$'), '');
        if (p == path) {
          result = body['d'];
        } else if (p.startsWith('$path/')) {
          final parts = p.substring(path.length + 1).split('/');
          final root = result is Map ? _map(result) : <String, dynamic>{};
          var node = root;
          for (var i = 0; i < parts.length - 1; i++) {
            final next = _map(node[parts[i]]);
            node[parts[i]] = next;
            node = next;
          }
          node[parts.last] = body['d'];
          result = root;
        }
      } else if (d['r'] == 1 && !done.isCompleted) {
        if (body['s'] != 'ok') lastError = 'firebase: ${body['s']}';
        done.complete(body['s'] == 'ok' ? result : null);
      }
    }

    final sub = ws.listen(
      (event) {
        try {
          final text = '$event';
          // الرسائل الكبيرة: أولاً عدد الأجزاء ثم الأجزاء نفسها.
          if (framesLeft == 0) {
            final count = int.tryParse(text);
            if (count != null) {
              framesLeft = count;
              buffer.clear();
              return;
            }
            handle(text);
          } else {
            buffer.write(text);
            framesLeft--;
            if (framesLeft == 0) handle(buffer.toString());
          }
        } catch (e) {
          if (!done.isCompleted) done.completeError(e);
        }
      },
      onError: (Object e) {
        if (!done.isCompleted) done.completeError(e);
      },
      onDone: () {
        if (!done.isCompleted) done.complete(result);
      },
    );
    try {
      return await done.future.timeout(const Duration(seconds: 15));
    } finally {
      await sub.cancel();
      unawaited(ws.close());
    }
  }

  /// يحول قائمة أو خريطة Firebase إلى: رقم -> عنصر.
  /// يستعمل الرقم المصرح به إن وجد، وإلا موقع العنصر (الفهارس التي تبدأ من 0 تصير من 1).
  static Map<int, Map<String, dynamic>> _numbered(dynamic node, List<String> fields) {
    final entries = <MapEntry<int, Map<String, dynamic>>>[];
    if (node is List) {
      for (var i = 0; i < node.length; i++) {
        if (node[i] is Map) entries.add(MapEntry(i, _map(node[i])));
      }
    } else if (node is Map) {
      var i = 0;
      for (final e in node.entries) {
        if (e.value is Map) {
          entries.add(MapEntry(int.tryParse('${e.key}') ?? i, _map(e.value)));
        }
        i++;
      }
    }
    final shift = entries.any((e) => e.key == 0) ? 1 : 0;
    final out = <int, Map<String, dynamic>>{};
    for (final e in entries) {
      final n = int.tryParse(_text(e.value, fields)) ?? (e.key + shift);
      if (n > 0) out[n] = e.value;
    }
    return out;
  }

  /// موسم -> (رقم الحلقة -> بياناتها).
  static Future<Map<int, Map<int, Map<String, dynamic>>>> _seasonTree(String key) async {
    final hit = _seasonCache[key];
    if (hit != null && (hit[0] as int) > DateTime.now().millisecondsSinceEpoch) {
      return hit[1] as Map<int, Map<int, Map<String, dynamic>>>;
    }
    lastError = '';
    dynamic data = await _firebaseGet('Data/$key/seasons');
    if (data == null) {
      await _loadCatalog();
      final raw = _byKey[key];
      data = raw == null ? null : _first(raw, const ['seasons', 'tvSeasons']);
    }
    final out = <int, Map<int, Map<String, dynamic>>>{};
    final seasons = _numbered(data, const ['season', 'season_number', 'seasonNumber']);
    for (final s in seasons.entries) {
      final episodes = _numbered(
        _first(s.value, const ['episodes', 'items', 'data']),
        const ['episode', 'episodeNumber', 'episode_number', 'episodeNo', 'episode_no', 'ep'],
      );
      if (episodes.isNotEmpty) out[s.key] = episodes;
    }
    // إن رُفضت قراءة كل المواسم دفعة واحدة، نقرأ كل موسم على حدة.
    if (out.isEmpty) {
      for (var n = 1; n <= 30; n++) {
        final episodes = _numbered(
          await _firebaseGet('Data/$key/seasons/$n/episodes'),
          const ['episode', 'episodeNumber', 'episode_number', 'episodeNo', 'episode_no', 'ep'],
        );
        if (episodes.isEmpty) break;
        out[n] = episodes;
      }
    }
    if (out.isEmpty) {
      srcLog('streamflix-seasons', 'key=$key data=${data.runtimeType}');
      return out;
    }
    if (_seasonCache.length >= 30) _seasonCache.remove(_seasonCache.keys.first);
    _seasonCache[key] = <Object>[DateTime.now().millisecondsSinceEpoch + 180000, out];
    return out;
  }

  static Future<List<Map<String, dynamic>>> seasons(String id) async {
    if (!SourceConfig.on('h')) return const [];
    final key = _raw(id).split('#').first;
    final tree = await _seasonTree(key);
    final out = <Map<String, dynamic>>[];
    for (final seasonNo in tree.keys.toList()..sort()) {
      final episodes = <Map<String, dynamic>>[];
      for (final epNo in tree[seasonNo]!.keys.toList()..sort()) {
        final name = _text(tree[seasonNo]![epNo], const ['name', 'title', 'episodename', 'episode_name']);
        final item = mkItem(
          id: '$prefix$key#${seasonNo}x$epNo',
          name: name.isEmpty ? 'الحلقة $epNo' : cleanTitle(name),
          kind: 'episode',
          season: seasonNo,
          episode: epNo,
          seriesId: '$prefix$key',
        );
        item['_s'] = 'h';
        episodes.add(item);
      }
      out.add(<String, dynamic>{'season': seasonNo, 'episodes': episodes});
    }
    return out;
  }

  static Future<List<Map<String, String>>> streams(String id) {
    final hit = _streamCache[id];
    if (hit != null && (hit[0] as int) > DateTime.now().millisecondsSinceEpoch) {
      return Future.value(hit[1] as List<Map<String, String>>);
    }
    return _streamJobs[id] ??= _loadStreams(id).then((value) {
      if (value.isNotEmpty) {
        if (_streamCache.length >= 40) _streamCache.remove(_streamCache.keys.first);
        _streamCache[id] = <Object>[
          DateTime.now().millisecondsSinceEpoch + 120000,
          value,
        ];
      }
      return value;
    }).whenComplete(() {
      _streamJobs.remove(id);
    });
  }

  static Future<List<Map<String, String>>> _loadStreams(String id) async {
    if (!SourceConfig.on('h')) return const [];
    final rawId = _raw(id);
    final match = RegExp(r'^(.*)#([1-9]\d*)x([1-9]\d*)$').firstMatch(rawId);
    final key = (match?.group(1) ?? rawId).split('#').first;
    await _loadCatalog();
    await _loadConfig();
    final rawItem = _byKey[key];
    final isSeries = match != null || (rawItem != null && _isTv(rawItem));
    var link = '';
    if (match != null) {
      final seasonNo = int.parse(match.group(2)!);
      final episodeNo = int.parse(match.group(3)!);
      final ep = (await _seasonTree(key))[seasonNo]?[episodeNo];
      if (ep != null) {
        link = _text(ep, const ['link', 'url', 'stream_url', 'streamUrl', 'play_url', 'playUrl', 'movieLink', 'movie_link', 'video', 'file', 'value']);
        if (link.isEmpty) {
          for (final source in _list(_first(ep, const ['sources', 'servers', 'links', 'streams']))) {
            link = _text(_map(source), const ['link', 'url', 'file', 'src']);
            if (link.isNotEmpty) break;
          }
        }
      }
    } else if (rawItem != null) {
      link = _text(rawItem,
          const ['movielink', 'movieLink', 'movie_link', 'link', 'url', 'stream_url', 'streamUrl', 'play_url', 'playUrl', 'video', 'file']);
    }
    if (link.isEmpty) return const [];
    final out = <Map<String, String>>[];
    for (final server in _serversFor(series: isSeries)) {
      final url = _resolveLink(link, server);
      if (url.isEmpty || out.any((x) => x['url']!.startsWith('$url|'))) continue;
      out.add(<String, String>{
        'url': '$url|User-Agent=${Uri.encodeComponent(_ua)}',
        'quality': _text(rawItem, const ['quality']),
        'id': key,
        'path': key,
        'provider': 'StreamFlix',
      });
    }
    return out;
  }

  static void clearCache() {
    _catalogRoot = null;
    _catalogItems = <dynamic>[];
    _serverConfig = null;
    _catalogUntil = null;
    _configUntil = null;
    _byKey.clear();
    _seasonCache.clear();
    _streamCache.clear();
    SrcNet.clear();
  }
}

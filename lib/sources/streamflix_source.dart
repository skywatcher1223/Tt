// lib/sources/streamflix_source.dart
// StreamFlix VOD source adapter. Registration in vod_sources.dart is separate.
import 'dart:async';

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
        final raw = await _getJson(
          Uri.parse('$_api/config/config-streamflix2.json'),
        );
        _serverConfig = _map(raw);
        _configUntil = DateTime.now().add(const Duration(minutes: 30));
      } catch (e) {
        srcLog('streamflix-config', e);
        _serverConfig = <String, dynamic>{};
        _configUntil = DateTime.now().add(const Duration(minutes: 2));
      } finally {
        _configTask = null;
      }
    }();
    await _configTask;
  }

  static String _serverFor({required bool series}) {
    final config = _serverConfig ?? const <String, dynamic>{};
    final configuredBase = SourceConfig.base('h');
    dynamic value = config[series ? 'tv' : 'movies'];
    if (series && (value == null || '$value'.trim().isEmpty)) value = config['series'];
    if (value == null || '$value'.trim().isEmpty) value = config['download'];
    var candidate = value is Map
        ? _text(value, const ['url', 'base', 'server', 'host'])
        : (value?.toString().trim() ?? '');
    if (candidate.isEmpty && configuredBase != null) candidate = configuredBase;
    if (candidate.isNotEmpty) {
      final uri = Uri.tryParse(candidate);
      if (uri != null && uri.hasAuthority &&
          (uri.scheme == 'https' || uri.scheme == 'http')) {
        return candidate.replaceFirst(RegExp(r'/+$'), '');
      }
      if (!candidate.contains('://') && candidate.contains('.')) {
        return 'https://${candidate.replaceFirst(RegExp(r'/+$'), '')}';
      }
    }
    return _fallbackServers.first;
  }

  static String _resolveLink(String raw, String server) {
    final link = raw.trim();
    if (link.isEmpty) return '';
    final uri = Uri.tryParse(link);
    if (uri != null && uri.hasAuthority &&
        (uri.scheme == 'https' || uri.scheme == 'http')) return link;
    final base = Uri.tryParse(server);
    if (base == null || !base.hasAuthority) return '';
    final resolved = base.resolve(link.startsWith('/') ? link : '/$link');
    return (resolved.scheme == 'https' || resolved.scheme == 'http')
        ? resolved.toString()
        : '';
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
      plot: _text(raw, const ['movieinfo', 'description', 'overview', 'plot']),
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
    final category = _text(raw, const ['category', 'categoryName', 'category_name', 'genre', 'genres', 'moviecategory', 'movieCategory']);
    if (category.isNotEmpty) {
      item['category'] = category;
      item['genres'] = category;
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
      final rawCategory = _first(raw, const ['categories', 'genres', 'genre', 'category', 'categoryName', 'category_name', 'moviecategory', 'movieCategory']);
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
    };
  }

  static Future<List<Map<String, dynamic>>> seasons(String id) async {
    if (!SourceConfig.on('h')) return const [];
    final key = _raw(id).split('#').first;
    final hit = _seasonCache[key];
    if (hit != null && (hit[0] as int) > DateTime.now().millisecondsSinceEpoch) {
      return hit[1] as List<Map<String, dynamic>>;
    }
    dynamic seasonData;
    try {
      seasonData = await _getJson(_firebaseUri('/Data/$key/seasons.json'));
    } catch (_) {
      seasonData = null;
    }
    if (seasonData == null || (seasonData is List && seasonData.isEmpty) || (seasonData is Map && seasonData.isEmpty)) {
      final raw = _byKey[key];
      seasonData = raw == null ? null : _first(raw, const ['seasons', 'season', 'episodes', 'tvSeasons']);
    }
    if (seasonData == null) return const [];
    final seasonNos = <int>[];
    final embeddedSeasons = <int, Map<String, dynamic>>{};
    if (seasonData is List) {
      for (var i = 0; i < seasonData.length; i++) {
        final value = seasonData[i];
        final map = _map(value);
        final n = int.tryParse(value is num || value is String ? '$value' : _text(map, const ['season', 'season_number', 'seasonNumber', 'number', 'key', 'id'])) ?? (i + 1);
        if (n > 0) {
          seasonNos.add(n);
          if (map.isNotEmpty) embeddedSeasons[n] = map;
        }
      }
    } else if (seasonData is Map) {
      final root = _map(seasonData);
      final nested = root['seasons'] ?? root['data'] ?? root['items'];
      if (nested is List) {
        for (var i = 0; i < nested.length; i++) {
          final map = _map(nested[i]);
          final n = int.tryParse(_text(map, const ['season', 'season_number', 'seasonNumber', 'number', 'key', 'id'])) ?? (i + 1);
          if (n > 0) {
            seasonNos.add(n);
            embeddedSeasons[n] = map;
          }
        }
      } else if (nested is Map) {
        for (final entry in nested.entries) {
          final map = _map(entry.value);
          final n = int.tryParse(entry.key) ?? int.tryParse(_text(map, const ['season', 'season_number', 'seasonNumber', 'number']));
          if (n != null && n > 0) {
            seasonNos.add(n);
            if (map.isNotEmpty) embeddedSeasons[n] = map;
          }
        }
      } else {
        for (final entry in root.entries) {
          final n = int.tryParse(entry.key);
          if (n != null && n > 0) seasonNos.add(n);
        }
      }
    }
    final uniqueSeasons = seasonNos.toSet().toList()..sort();
    final out = <Map<String, dynamic>>[];
    for (final seasonNo in uniqueSeasons) {
      dynamic episodeRoot;
      try {
        episodeRoot = await _getJson(
          _firebaseUri('/Data/$key/seasons/$seasonNo/episodes.json'),
        );
      } catch (_) {
        episodeRoot = _first(embeddedSeasons[seasonNo] ?? const <String, dynamic>{}, const ['episodes', 'items', 'data']);
      }
      if (episodeRoot == null || (episodeRoot is List && episodeRoot.isEmpty) || (episodeRoot is Map && episodeRoot.isEmpty)) {
        episodeRoot = _first(embeddedSeasons[seasonNo] ?? const <String, dynamic>{}, const ['episodes', 'items', 'data']);
      }
      if (episodeRoot == null) continue;
      final episodes = <Map<String, dynamic>>[];
      for (final value in _list(episodeRoot)) {
        final ep = _map(value);
        final epNo = int.tryParse(_text(ep,
            const ['episode', 'episodeNumber', 'episode_number', 'episodeNo', 'episode_no', 'ep', 'key', 'number', 'id']));
        if (epNo == null || epNo < 1) continue;
        final name = _text(ep, const ['name', 'title', 'episodename', 'episode_name']);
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
      episodes.sort((a, b) =>
          (int.tryParse('${a['episode_num']}') ?? 0)
              .compareTo(int.tryParse('${b['episode_num']}') ?? 0));
      if (episodes.isNotEmpty) out.add({'season': seasonNo, 'episodes': episodes});
    }
    if (_seasonCache.length >= 30) _seasonCache.remove(_seasonCache.keys.first);
    _seasonCache[key] = <Object>[
      DateTime.now().millisecondsSinceEpoch + 180000,
      out,
    ];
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
    }).whenComplete(() => _streamJobs.remove(id));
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
      final episodeRoot = await _getJson(
        _firebaseUri('/Data/$key/seasons/$seasonNo/episodes.json'),
      );
      for (final value in _list(episodeRoot)) {
        final ep = _map(value);
        final n = int.tryParse(_text(ep,
            const ['episode', 'episodeNumber', 'episode_number', 'episodeNo', 'episode_no', 'ep', 'key', 'number', 'id']));
        if (n == episodeNo) {
          link = _text(ep, const ['link', 'url', 'stream_url', 'streamUrl', 'play_url', 'playUrl', 'movieLink', 'movie_link', 'video', 'file', 'value']);
          if (link.isEmpty) {
            final sources = _list(_first(ep, const ['sources', 'servers', 'links', 'streams']));
            for (final source in sources) {
              final sm = _map(source);
              link = _text(sm, const ['link', 'url', 'file', 'src']);
              if (link.isNotEmpty) break;
            }
          }
          break;
        }
      }
    } else if (rawItem != null) {
      link = _text(rawItem,
          const ['movielink', 'movieLink', 'movie_link', 'link', 'url', 'stream_url', 'streamUrl', 'play_url', 'playUrl', 'video', 'file']);
    }
    if (link.isEmpty) return const [];
    final url = _resolveLink(link, _serverFor(series: isSeries));
    if (url.isEmpty) return const [];
    return <Map<String, String>>[
      <String, String>{
        'url': '$url|User-Agent=${Uri.encodeComponent(_ua)}',
        'quality': _text(rawItem, const ['quality', 'moviequality']),
        'id': key,
        'path': key,
        'provider': 'StreamFlix',
      },
    ];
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

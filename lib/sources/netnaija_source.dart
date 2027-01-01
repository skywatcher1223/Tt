// Netnaija.film source adapter. Data and stream resolution are proxied through HA TV backend.
import '../ha_service.dart';
import 'src_net.dart';

class NetnaijaSource {
  static const String prefix = 'nn:';
  static bool owns(String id) => id.startsWith(prefix);

  static String _path(String id) {
    final p = id.startsWith(prefix) ? id.substring(prefix.length) : id;
    if (p.isEmpty || p.contains('..') || p.startsWith('http')) {
      throw const FormatException('Invalid Netnaija id');
    }
    return p.replaceFirst(RegExp(r'^/?movieDetail/'), '').replaceFirst(RegExp(r'^/+'), '');
  }

  static Map<String, dynamic> _map(Map raw) {
    final path = '${raw['id'] ?? ''}'.startsWith(prefix)
        ? '${raw['id']}'.substring(prefix.length)
        : '${raw['detailPath'] ?? ''}';
    final kind = '${raw['kind'] ?? 'movie'}' == 'series' ? 'series' : 'movie';
    final item = mkItem(
      id: '$prefix$path',
      name: txt(raw, ['name', 'title']),
      kind: kind,
      logo: txt(raw, ['logo_url', 'poster']),
      backdrop: txt(raw, ['backdrop_url', 'logo_url', 'poster']),
      plot: txt(raw, ['plot', 'description']),
      year: txt(raw, ['year']),
      rating: parseRating(raw),
    );
    final genres = txt(raw, ['genres', 'genre']);
    if (genres.isNotEmpty) item['genres'] = genres;
    final country = txt(raw, ['country']);
    if (country.isNotEmpty) item['country'] = country;
    return item;
  }

  static Future<List<Map<String, dynamic>>> catalog({
    required bool series, String q = '', int page = 1,
  }) async {
    Map<String, dynamic> result;
    if (q.trim().isNotEmpty) {
      result = await HaService.netnaijaSearch(q.trim(), page: page, subjectType: 0);
    } else if (page > 1) {
      result = await HaService.netnaijaTrending(page: page);
    } else {
      result = await HaService.netnaijaHome();
      final sections = result['sections'];
      final all = <Map<String, dynamic>>[];
      if (sections is List) {
        for (final section in sections) {
          if (section is! Map || section['items'] is! List) continue;
          for (final raw in section['items'] as List) {
            if (raw is Map) all.add(Map<String, dynamic>.from(raw));
          }
        }
      }
      if (all.isNotEmpty) {
        final seen = <String>{};
        return [
          for (final raw in all)
            if ('${raw['kind']}' == (series ? 'series' : 'movie') &&
                seen.add('${raw['id']}'))
              _map(raw),
        ];
      }
      result = await HaService.netnaijaTrending();
    }
    final rawItems = result['items'];
    if (result['success'] != true || rawItems is! List) return const [];
    return [
      for (final raw in rawItems)
        if (raw is Map && '${raw['kind']}' == (series ? 'series' : 'movie'))
          _map(Map<String, dynamic>.from(raw)),
    ];
  }

  static Future<List<Map<String, dynamic>>> shelves({required bool series}) async {
    final result = await HaService.netnaijaHome();
    final sections = result['sections'];
    if (sections is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final raw in sections) {
      if (raw is! Map || raw['items'] is! List) continue;
      final items = <Map<String, dynamic>>[
        for (final item in raw['items'] as List)
          if (item is Map && '${item['kind']}' == (series ? 'series' : 'movie'))
            _map(Map<String, dynamic>.from(item)),
      ];
      if (items.length >= 2) {
        out.add(<String, dynamic>{
          'title': txt(raw, ['title']).isEmpty ? 'Netnaija' : txt(raw, ['title']),
          'id': '',
          'items': items,
          '_s': 'f',
        });
      }
    }
    if (out.isNotEmpty) return out;
    final trending = await catalog(series: series);
    return trending.isEmpty ? const [] : [
      <String, dynamic>{'title': 'الأكثر رواجاً', 'id': '', 'items': trending, '_s': 'f'}
    ];
  }

  static Future<Map<String, dynamic>> detail(String id) async {
    final result = await HaService.netnaijaDetail(_path(id));
    final raw = result['item'];
    if (result['success'] != true || raw is! Map) return const {};
    final out = <String, dynamic>{};
    final plot = txt(raw, ['plot']);
    if (plot.isNotEmpty) out['plot'] = plot;
    final year = int.tryParse(txt(raw, ['year']));
    if (year != null) out['year'] = year;
    final rating = parseRating(raw);
    if (rating != null) out['rating'] = rating;
    final poster = txt(raw, ['logo_url']);
    if (poster.isNotEmpty) out['logo_url'] = poster;
    final backdrop = txt(raw, ['backdrop_url']);
    if (backdrop.isNotEmpty) out['backdrop_url'] = backdrop;
    final genres = txt(raw, ['genres']);
    if (genres.isNotEmpty) out['genres'] = genres;
    return out;
  }

  static Future<List<Map<String, String>>> streams(String id) async {
    final result = await HaService.netnaijaStreams(_path(id));
    final raw = result['streams'];
    if (result['success'] != true || raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is Map && txt(item, ['url']).startsWith('https://'))
          <String, String>{
            'url': txt(item, ['url']),
            'quality': txt(item, ['quality']).isEmpty ? 'Auto' : txt(item, ['quality']),
          },
    ];
  }
}
